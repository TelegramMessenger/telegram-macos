import Foundation
import Virtualization

public final class HarnessVirtualMachine: NSObject, VZVirtualMachineDelegate, VZVirtioSocketListenerDelegate {
    public enum Mode {
        case provision
        case run
        case maintenance
    }

    private let paths: HarnessPaths
    private let config: HarnessConfig
    private let mode: Mode
    private let proxy: ProxyServer
    private let journal: Journal
    private let diskURL: URL
    private let display: Bool
    public private(set) var machine: VZVirtualMachine?
    private let listener = VZVirtioSocketListener()
    private var consoleHandle: FileHandle?
    public var onStop: ((Error?) -> Void)?
    public var stopRequested = false
    public var stopFailure: String?
    public private(set) var neverStarted = false

    public init(paths: HarnessPaths, config: HarnessConfig, mode: Mode, proxy: ProxyServer, journal: Journal, disk: URL? = nil, display: Bool = false) {
        self.paths = paths
        self.display = display
        self.diskURL = disk ?? paths.disk
        self.config = config
        self.mode = mode
        self.proxy = proxy
        self.journal = journal
    }

    public func start() throws {
        let configuration = try makeConfiguration()
        let machine = VZVirtualMachine(configuration: configuration)
        machine.delegate = self
        self.machine = machine
        listener.delegate = self
        machine.start { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                if let device = machine.socketDevices.first as? VZVirtioSocketDevice {
                    device.setSocketListener(self.listener, forPort: GuestScripts.proxyPort)
                }
                self.journal.log("vm", "started (\(self.startDescription))")
            case let .failure(error):
                self.neverStarted = true
                self.onStop?(HarnessError.virtualMachine("failed to start: \(error.localizedDescription)"))
            }
        }
    }

    public var configuredMemoryMB: UInt64 {
        return max(VZVirtualMachineConfiguration.minimumAllowedMemorySize, min(config.memoryMB * 1024 * 1024, VZVirtualMachineConfiguration.maximumAllowedMemorySize)) / 1_048_576
    }

    public func setMemoryTarget(megabytes: UInt64?) {
        let full = configuredMemoryMB
        let wanted = min(megabytes ?? full, full)
        let bytes = max(VZVirtualMachineConfiguration.minimumAllowedMemorySize, wanted * 1_048_576)
        DispatchQueue.main.async { [weak self] in
            guard let self, let device = self.machine?.memoryBalloonDevices.first as? VZVirtioTraditionalMemoryBalloonDevice, self.machine?.state == .running else {
                return
            }
            device.targetVirtualMachineMemorySize = bytes / 1_048_576 * 1_048_576
        }
    }

    public func connectToGuest(port: UInt32) throws -> Int32 {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Int32, Error> = .failure(AgentLinkError.notConnected)
        DispatchQueue.main.async { [weak self] in
            guard let device = self?.machine?.socketDevices.first as? VZVirtioSocketDevice else {
                semaphore.signal()
                return
            }
            device.connect(toPort: port) { connectResult in
                switch connectResult {
                case let .success(connection):
                    let fd = dup(connection.fileDescriptor)
                    connection.close()
                    result = fd >= 0 ? .success(fd) : .failure(AgentLinkError.transport("dup failed"))
                case let .failure(error):
                    result = .failure(AgentLinkError.transport(error.localizedDescription))
                }
                semaphore.signal()
            }
        }
        if semaphore.wait(timeout: .now() + 10) == .timedOut {
            throw AgentLinkError.transport("vsock connect timed out")
        }
        return try result.get()
    }

    public func stop(graceful: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.stop(graceful: graceful)
            }
            return
        }
        guard let machine else { return }
        if graceful, machine.canRequestStop {
            try? machine.requestStop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                self?.forceStop()
            }
        } else {
            forceStop()
        }
    }

    public private(set) var wasForced = false

    private var startDescription: String {
        switch mode {
        case .run:
            return (display ? "with a screen, " : "") + (config.internet ? "NAT internet attached, model keys stay on the host" : "isolated, no network device, vsock only")
        case .maintenance, .provision:
            return "maintenance, NAT network attached"
        }
    }

    private func forceStop() {
        guard let machine, machine.canStop else { return }
        wasForced = true
        machine.stop { [weak self] error in
            self?.onStop?(error)
        }
    }

    public func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        journal.log("vm", "guest stopped")
        onStop?(nil)
    }

    public func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        journal.log("vm", "stopped with error: \(HarnessMessage.diagnostic(error))")
        onStop?(error)
    }

    public func listener(_ listener: VZVirtioSocketListener, shouldAcceptNewConnection connection: VZVirtioSocketConnection, from socketDevice: VZVirtioSocketDevice) -> Bool {
        let fd = dup(connection.fileDescriptor)
        let privileged = connection.sourcePort <= GuestGuardian.reservedPortLimit
        connection.close()
        guard fd >= 0 else { return false }
        proxy.accept(fd: fd, privileged: privileged)
        return true
    }

    private func makeConfiguration() throws -> VZVirtualMachineConfiguration {
        let configuration = VZVirtualMachineConfiguration()
        configuration.cpuCount = max(VZVirtualMachineConfiguration.minimumAllowedCPUCount, min(config.cpus, VZVirtualMachineConfiguration.maximumAllowedCPUCount))
        configuration.memorySize = max(VZVirtualMachineConfiguration.minimumAllowedMemorySize, min(config.memoryMB * 1024 * 1024, VZVirtualMachineConfiguration.maximumAllowedMemorySize))

        let platform = VZGenericPlatformConfiguration()
        platform.machineIdentifier = try loadMachineIdentifier()
        configuration.platform = platform

        let bootLoader = VZEFIBootLoader()
        bootLoader.variableStore = try loadVariableStore()
        configuration.bootLoader = bootLoader

        var storage: [VZStorageDeviceConfiguration] = []
        let disk = try VZDiskImageStorageDeviceAttachment(url: diskURL, readOnly: false, cachingMode: .cached, synchronizationMode: .full)
        storage.append(VZVirtioBlockDeviceConfiguration(attachment: disk))
        if mode == .provision {
            let seed = try VZDiskImageStorageDeviceAttachment(url: paths.seed, readOnly: true)
            storage.append(VZVirtioBlockDeviceConfiguration(attachment: seed))
        }
        if mode != .run || config.internet {
            let network = VZVirtioNetworkDeviceConfiguration()
            network.attachment = VZNATNetworkDeviceAttachment()
            configuration.networkDevices = [network]
        } else {
            configuration.networkDevices = []
        }
        configuration.storageDevices = storage

        if let size = (try? FileManager.default.attributesOfItem(atPath: paths.console.path))?[.size] as? Int, size > 0 {
            try? FileManager.default.removeItem(at: paths.previousConsole)
            try? FileManager.default.moveItem(at: paths.console, to: paths.previousConsole)
        }
        FileManager.default.createFile(atPath: paths.console.path, contents: nil)
        let console = try FileHandle(forWritingTo: paths.console)
        consoleHandle = console
        let serial = VZVirtioConsoleDeviceSerialPortConfiguration()
        serial.attachment = VZFileHandleSerialPortAttachment(fileHandleForReading: nil, fileHandleForWriting: console)
        configuration.serialPorts = [serial]

        if display {
            let graphics = VZVirtioGraphicsDeviceConfiguration()
            graphics.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: HarnessPlugins.desktopWidth, heightInPixels: HarnessPlugins.desktopHeight)]
            configuration.graphicsDevices = [graphics]
            configuration.keyboards = [VZUSBKeyboardConfiguration()]
            configuration.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        }

        configuration.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        configuration.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]
        configuration.socketDevices = [VZVirtioSocketDeviceConfiguration()]

        try configuration.validate()
        return configuration
    }

    private func loadMachineIdentifier() throws -> VZGenericMachineIdentifier {
        if let data = try? Data(contentsOf: paths.machineIdentifier), let identifier = VZGenericMachineIdentifier(dataRepresentation: data) {
            return identifier
        }
        let identifier = VZGenericMachineIdentifier()
        try identifier.dataRepresentation.write(to: paths.machineIdentifier)
        return identifier
    }

    private func loadVariableStore() throws -> VZEFIVariableStore {
        if FileManager.default.fileExists(atPath: paths.efiVariables.path) {
            return VZEFIVariableStore(url: paths.efiVariables)
        }
        return try VZEFIVariableStore(creatingVariableStoreAt: paths.efiVariables)
    }
}
