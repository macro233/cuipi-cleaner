import AppKit
import Darwin
import Foundation

struct SystemMetrics: Equatable {
    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0
    var cpuUsagePercent: Double = 0
    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    var memoryUsagePercent: Double = 0

    var memoryFreeGB: Double {
        max(0, memoryTotalGB - memoryUsedGB)
    }

    static func formatSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return "0K/s"
        } else if bytesPerSec < 1_048_576 {
            return String(format: "%.0fK/s", bytesPerSec / 1024.0)
        } else if bytesPerSec < 10_485_760 {
            return String(format: "%.1fM/s", bytesPerSec / 1_048_576.0)
        } else {
            return String(format: "%.0fM/s", bytesPerSec / 1_048_576.0)
        }
    }

    static func formatCompactSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return "0K"
        } else if bytesPerSec < 1_048_576 {
            return String(format: "%.0fK", bytesPerSec / 1024.0)
        } else {
            return String(format: "%.1fM", bytesPerSec / 1_048_576.0)
        }
    }
}

/// 纯原生 Darwin 内核实时监控（getifaddrs 网速 + Mach CPU/内存），支持动态降频、息屏休眠与低电量自适应
@MainActor
final class SystemMonitorService: ObservableObject {
    enum SamplingMode: Equatable {
        case paused          // 息屏或不可见：完全停止轮询（0 唤醒）
        case foreground      // 主窗口总览页或顶部弹窗打开：3 秒采样
        case menuBarLive     // 仅顶部栏显示网速：5 秒采样
        case menuBarLight    // 仅顶部栏显示内存/磁盘/CPU（无网速）：15 秒采样
    }

    @Published var metrics = SystemMetrics()

    private var timer: Timer?
    private var mode: SamplingMode = .foreground
    private var isScreenAsleep: Bool = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var powerObserver: NSObjectProtocol?

    private var prevInBytes: UInt64 = 0
    private var prevOutBytes: UInt64 = 0
    private var prevSampleTime: Date?
    private var prevCPUTicks: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?

    init() {
        let net = Self.readNetworkBytes()
        prevInBytes = net.inBytes
        prevOutBytes = net.outBytes
        prevSampleTime = Date()
        prevCPUTicks = Self.readCPUTicks()
        sampleNow()
        registerPowerAndSleepObservers()
        rescheduleTimer()
    }

    deinit {
        timer?.invalidate()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
        }
        if let powerObserver {
            NotificationCenter.default.removeObserver(powerObserver)
        }
    }

    func setMode(_ newMode: SamplingMode) {
        guard mode != newMode else { return }
        mode = newMode
        rescheduleTimer()
    }

    func refreshOnce() {
        guard !isScreenAsleep else { return }
        sampleNow()
    }

    private func registerPowerAndSleepObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let sleepNames: [Notification.Name] = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification
        ]
        for name in sleepNames {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isScreenAsleep = true
                    self?.rescheduleTimer()
                }
            }
            workspaceObservers.append(obs)
        }

        let wakeNames: [Notification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification
        ]
        for name in wakeNames {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.isScreenAsleep = false
                    // 唤醒后重置基准，避免息屏期间累计字节算出异常瞬时网速
                    let net = Self.readNetworkBytes()
                    self.prevInBytes = net.inBytes
                    self.prevOutBytes = net.outBytes
                    self.prevSampleTime = Date()
                    self.prevCPUTicks = Self.readCPUTicks()
                    self.rescheduleTimer()
                }
            }
            workspaceObservers.append(obs)
        }

        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rescheduleTimer()
            }
        }
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil

        guard !isScreenAsleep, mode != .paused else { return }

        let baseInterval: TimeInterval
        switch mode {
        case .paused:
            return
        case .foreground:
            baseInterval = 3.0
        case .menuBarLive:
            baseInterval = 5.0
        case .menuBarLight:
            baseInterval = 15.0
        }

        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let interval = isLowPower ? baseInterval * 2.0 : baseInterval

        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNow()
            }
        }
        // 允许 macOS 合并定时器唤醒，大幅降低 CPU 唤醒次数与能耗
        t.tolerance = interval * 0.35
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func sampleNow() {
        let now = Date()
        let net = Self.readNetworkBytes()
        var downSpeed: Double = 0
        var upSpeed: Double = 0

        if let prevTime = prevSampleTime {
            let dt = now.timeIntervalSince(prevTime)
            if dt > 0.2 {
                let dIn = UInt32(truncatingIfNeeded: net.inBytes) &- UInt32(truncatingIfNeeded: prevInBytes)
                let dOut = UInt32(truncatingIfNeeded: net.outBytes) &- UInt32(truncatingIfNeeded: prevOutBytes)
                downSpeed = Double(dIn) / dt
                upSpeed = Double(dOut) / dt
            }
        }
        prevInBytes = net.inBytes
        prevOutBytes = net.outBytes
        prevSampleTime = now

        // CPU
        var cpuPct: Double = metrics.cpuUsagePercent
        if let cur = Self.readCPUTicks() {
            if let prev = prevCPUTicks {
                let du = Double(cur.user &- prev.user)
                let ds = Double(cur.system &- prev.system)
                let di = Double(cur.idle &- prev.idle)
                let dn = Double(cur.nice &- prev.nice)
                let total = du + ds + di + dn
                if total > 0 {
                    cpuPct = min(100, max(0, ((du + ds + dn) / total) * 100.0))
                }
            }
            prevCPUTicks = cur
        }

        // Memory
        let mem = Self.readMemoryUsage()

        // 按显示精度量化，无实质变化时不触发 @Published 广播与 UI 重绘
        let next = SystemMetrics(
            downloadBytesPerSec: downSpeed < 1024 ? 0 : downSpeed,
            uploadBytesPerSec: upSpeed < 1024 ? 0 : upSpeed,
            cpuUsagePercent: cpuPct.rounded(),
            memoryUsedGB: (mem.usedGB * 10).rounded() / 10.0,
            memoryTotalGB: mem.totalGB,
            memoryUsagePercent: mem.percent.rounded()
        )
        if next != metrics {
            metrics = next
        }
    }

    /// 读取所有活跃物理/VPN 网卡（排除 lo0）累计收发字节数
    private static func readNetworkBytes() -> (inBytes: UInt64, outBytes: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return (0, 0)
        }
        defer { freeifaddrs(ifaddr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let data = current.pointee.ifa_data {
                let name = String(cString: current.pointee.ifa_name)
                // 仅统计 en*（Wi-Fi/以太网）与 pdp_ip* / utun* 避免虚拟桥接重复计数
                if name.hasPrefix("en") {
                    let netData = data.assumingMemoryBound(to: if_data.self).pointee
                    totalIn &+= UInt64(netData.ifi_ibytes)
                    totalOut &+= UInt64(netData.ifi_obytes)
                }
            }
            ptr = current.pointee.ifa_next
        }
        return (totalIn, totalOut)
    }

    private static func readCPUTicks() -> (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)? {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return (info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3)
    }

    private static func readMemoryUsage() -> (usedGB: Double, totalGB: Double, percent: Double) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / 1_073_741_824.0

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)

        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var vmStats = vm_statistics64_data_t()
        let res = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard res == KERN_SUCCESS else { return (0, totalGB, 0) }

        let active = Double(vmStats.active_count) * Double(pageSize)
        let wired = Double(vmStats.wire_count) * Double(pageSize)
        let compressed = Double(vmStats.compressor_page_count) * Double(pageSize)
        let usedBytes = active + wired + compressed
        let usedGB = usedBytes / 1_073_741_824.0
        let pct = totalBytes > 0 ? min(100, max(0, (usedBytes / totalBytes) * 100.0)) : 0
        return (usedGB, totalGB, pct)
    }
}
