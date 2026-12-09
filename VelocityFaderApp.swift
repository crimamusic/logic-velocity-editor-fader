import AppKit
import ApplicationServices
import CoreMIDI
import Foundation

private func axString(_ element: AXUIElement, _ attribute: String) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
        return nil
    }
    return value as? String
}

private func findVelocitySlider(in app: AXUIElement) -> AXUIElement? {
    var orderedWindows: [AXUIElement] = []
    for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
        var windowValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, attribute as CFString, &windowValue) == .success,
           let windowValue,
           CFGetTypeID(windowValue) == AXUIElementGetTypeID() {
            orderedWindows.append(windowValue as! AXUIElement)
        }
    }

    var windowsValue: CFTypeRef?
    if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsValue) == .success,
       let windows = windowsValue as? [AXUIElement] {
        orderedWindows.append(contentsOf: windows)
    }

    var visited = 0
    for window in orderedWindows {
        var pending = [(window, 0)]
        var nextIndex = 0
        while nextIndex < pending.count && visited < 10_000 {
            let (element, depth) = pending[nextIndex]
            nextIndex += 1
            visited += 1

            if axString(element, kAXRoleAttribute as String) == kAXSliderRole as String {
                let help = (axString(element, kAXHelpAttribute as String) ?? "").lowercased()
                if help.contains("velocity") || help.contains("anschlagdynamik") {
                    var settable = DarwinBoolean(false)
                    if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success,
                       settable.boolValue {
                        return element
                    }
                }
            }

            guard depth < 60 else { continue }
            var childrenValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
                  let children = childrenValue as? [AXUIElement] else {
                continue
            }
            pending.append(contentsOf: children.map { ($0, depth + 1) })
        }
        if visited >= 10_000 { break }
    }
    return nil
}

private final class LogicVelocity {
    private static let minimumVelocity = 1
    private static let maximumVelocity = 127

    private let app: AXUIElement
    private var slider: AXUIElement?
    private var sliderMinimum: Double?
    private var sliderMaximum: Double?

    init() throws {
        guard AXIsProcessTrusted() else {
            throw HelperError.accessibilityPermission
        }
        guard let process = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.logic10"
        }) else {
            throw HelperError.logicNotRunning
        }

        app = AXUIElementCreateApplication(process.processIdentifier)
        slider = findVelocitySlider(in: app)
        guard let slider else {
            throw HelperError.velocitySliderNotFound
        }
        try updateSliderRange(slider)
    }

    func set(_ controllerValue: UInt8) -> Result<UInt8, VelocityWriteError> {
        let velocity = min(
            Self.maximumVelocity,
            max(Self.minimumVelocity, Int(controllerValue))
        )
        guard let value = axValue(for: velocity) else {
            return .failure(.rangeUnavailable)
        }

        if let slider {
            switch write(value, to: slider) {
            case .success:
                return .success(UInt8(velocity))
            case .failure(.writeRejected(_)):
                break
            case .failure(let error):
                return .failure(error)
            }
        }

        guard let refreshed = findVelocitySlider(in: app) else {
            slider = nil
            return .failure(.sliderNotFound)
        }
        slider = refreshed
        guard (try? updateSliderRange(refreshed)) != nil else {
            return .failure(.rangeUnavailable)
        }
        guard let refreshedValue = axValue(for: velocity) else {
            return .failure(.rangeUnavailable)
        }
        return write(refreshedValue, to: refreshed).map { _ in UInt8(velocity) }
    }

    private func updateSliderRange(_ slider: AXUIElement) throws {
        guard let minimum = axNumber(slider, kAXMinValueAttribute as String),
              let maximum = axNumber(slider, kAXMaxValueAttribute as String),
              maximum > minimum else {
            throw HelperError.velocitySliderRangeUnavailable
        }
        sliderMinimum = minimum
        sliderMaximum = maximum
    }

    private func axValue(for velocity: Int) -> NSNumber? {
        guard let sliderMinimum, let sliderMaximum else { return nil }
        let fraction = Double(velocity) / Double(Self.maximumVelocity)
        return NSNumber(value: sliderMinimum + fraction * (sliderMaximum - sliderMinimum))
    }

    private func write(
        _ value: NSNumber,
        to slider: AXUIElement
    ) -> Result<Void, VelocityWriteError> {
        let writeStatus = AXUIElementSetAttributeValue(
            slider,
            kAXValueAttribute as CFString,
            value
        )
        guard writeStatus == .success else {
            return .failure(.writeRejected(String(describing: writeStatus)))
        }
        return .success(())
    }

}

private enum VelocityWriteError: Error, CustomStringConvertible {
    case rangeUnavailable
    case sliderNotFound
    case writeRejected(String)

    var description: String {
        switch self {
        case .rangeUnavailable:
            return "Velocity slider range unavailable."
        case .sliderNotFound:
            return "Velocity slider not found."
        case .writeRejected(let status):
            return "AX write rejected (\(status))."
        }
    }
}

private func axNumber(_ element: AXUIElement, _ attribute: String) -> Double? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
          let number = value as? NSNumber,
          number.doubleValue.isFinite else {
        return nil
    }
    return number.doubleValue
}

private enum HelperError: LocalizedError {
    case accessibilityPermission
    case logicNotRunning
    case velocitySliderNotFound
    case velocitySliderRangeUnavailable
    case midi(OSStatus)

    var errorDescription: String? {
        switch self {
        case .accessibilityPermission:
            return "Grant Velocity Fader access in System Settings > Privacy & Security > Accessibility, then quit and reopen the app."
        case .logicNotRunning:
            return "Open Logic Pro before starting the fader."
        case .velocitySliderNotFound:
            return "Open Logic's Piano Roll and select at least one note."
        case .velocitySliderRangeUnavailable:
            return "Logic's Velocity slider does not expose a usable Accessibility range."
        case .midi(let status):
            return "CoreMIDI error \(status). Check the selected MIDI input and its connection."
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private struct MIDIInputSource {
        let endpoint: MIDIEndpointRef
        let uniqueID: Int32
        let name: String
    }

    private struct PendingMIDIUpdate {
        let value: UInt8
        let target: LogicVelocity
        let session: Int
        let sequence: UInt64
    }

    private var window: NSWindow!
    private var statusField: NSTextField!
    private var inputField: NSTextField!
    private var resultField: NSTextField!
    private var midiSourceSelector: NSPopUpButton!
    private var channelSelector: NSPopUpButton!
    private var controllerSelector: NSPopUpButton!
    private var startButton: NSButton!
    private var stopButton: NSButton!
    private var refreshMIDISourcesButton: NSButton!
    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var source = MIDIEndpointRef()
    private var midiSources: [MIDIInputSource] = []
    private var target: LogicVelocity?
    private var listening = false
    private var connecting = false
    private var connectionAttempt = 0
    private let midiUpdateQueue = DispatchQueue(
        label: "local.velocityfader.midi-update",
        qos: .userInteractive
    )
    private let pendingUpdateLock = NSLock()
    private var activeMIDISession: Int?
    private var initialControllerValue: UInt8?
    private var faderMovementObserved = false
    private var latestMIDISequence: UInt64 = 0
    private var pendingCCDisplayValue: UInt8?
    private var ccDisplayScheduled = false
    private var listeningStatusMessage = "Listening"

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopListening()
    }

    private func buildMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        appMenuItem.title = "Velocity Fader"
        let appMenu = NSMenu()
        let hideItem = NSMenuItem(
            title: "Hide Velocity Fader",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        hideItem.target = NSApp
        hideItem.keyEquivalentModifierMask = [.command]
        appMenu.addItem(hideItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(
            title: "Quit Velocity Fader",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func buildWindow() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 360))
        window = NSWindow(
            contentRect: content.frame,
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Logic Velocity Fader 0.24"
        window.center()

        let title = NSTextField(labelWithString: "Edit selected Piano Roll note velocity")
        title.font = .boldSystemFont(ofSize: 16)
        title.frame = NSRect(x: 24, y: 310, width: 412, height: 24)
        content.addSubview(title)

        let instructions = NSTextField(wrappingLabelWithString:
            "Select note(s) in Logic Pro, then choose the MIDI input and fader channel/CC below.")
        instructions.frame = NSRect(x: 24, y: 266, width: 412, height: 38)
        content.addSubview(instructions)

        let midiSourceLabel = NSTextField(labelWithString: "MIDI input")
        midiSourceLabel.frame = NSRect(x: 24, y: 232, width: 90, height: 22)
        content.addSubview(midiSourceLabel)

        midiSourceSelector = NSPopUpButton(frame: NSRect(x: 112, y: 228, width: 246, height: 26))
        content.addSubview(midiSourceSelector)

        refreshMIDISourcesButton = NSButton(
            title: "Refresh",
            target: self,
            action: #selector(refreshMIDISources)
        )
        refreshMIDISourcesButton.frame = NSRect(x: 366, y: 228, width: 70, height: 26)
        content.addSubview(refreshMIDISourcesButton)

        let channelLabel = NSTextField(labelWithString: "MIDI channel")
        channelLabel.frame = NSRect(x: 24, y: 190, width: 105, height: 22)
        content.addSubview(channelLabel)

        channelSelector = NSPopUpButton(frame: NSRect(x: 126, y: 186, width: 80, height: 26))
        channelSelector.addItems(withTitles: (1...16).map(String.init))
        channelSelector.selectItem(at: 0)
        content.addSubview(channelSelector)

        let controllerLabel = NSTextField(labelWithString: "CC number")
        controllerLabel.frame = NSRect(x: 238, y: 190, width: 78, height: 22)
        content.addSubview(controllerLabel)

        controllerSelector = NSPopUpButton(frame: NSRect(x: 316, y: 186, width: 100, height: 26))
        controllerSelector.addItems(withTitles: (0...127).map(String.init))
        controllerSelector.selectItem(at: 85)
        content.addSubview(controllerSelector)

        statusField = NSTextField(labelWithString: "Stopped")
        statusField.frame = NSRect(x: 24, y: 148, width: 412, height: 22)
        content.addSubview(statusField)

        inputField = NSTextField(labelWithString: "Latest CC input: —")
        inputField.frame = NSRect(x: 24, y: 117, width: 412, height: 22)
        content.addSubview(inputField)

        resultField = NSTextField(labelWithString: "Last request: —")
        resultField.frame = NSRect(x: 24, y: 89, width: 412, height: 22)
        content.addSubview(resultField)

        startButton = NSButton(title: "Start", target: self, action: #selector(startListening))
        startButton.frame = NSRect(x: 24, y: 34, width: 90, height: 30)
        content.addSubview(startButton)

        stopButton = NSButton(title: "Stop", target: self, action: #selector(stopListening))
        stopButton.frame = NSRect(x: 122, y: 34, width: 90, height: 30)
        stopButton.isEnabled = false
        content.addSubview(stopButton)

        refreshMIDISources()
        window.contentView = content
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func startListening() {
        guard !listening, !connecting else { return }
        let channel = channelSelector.indexOfSelectedItem + 1
        let controller = controllerSelector.indexOfSelectedItem
        guard (1...16).contains(channel), (0...127).contains(controller) else {
            statusField.stringValue = "Choose a MIDI channel and CC number."
            return
        }
        let sourceIndex = midiSourceSelector.indexOfSelectedItem
        guard midiSources.indices.contains(sourceIndex) else {
            statusField.stringValue = "Choose a MIDI input source. Connect a device and refresh the list."
            return
        }
        let selectedSource = midiSources[sourceIndex]

        connecting = true
        connectionAttempt += 1
        let attempt = connectionAttempt
        statusField.stringValue =
            "Connecting to \(selectedSource.name)… (channel \(channel), CC \(controller))"
        resetValueDisplay()
        startButton.isEnabled = false
        stopButton.isEnabled = true
        setConfigurationEnabled(false)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let velocityTarget = try LogicVelocity()
                DispatchQueue.main.async {
                    guard let self,
                          self.connecting,
                          self.connectionAttempt == attempt else { return }
                    self.connectToMIDI(
                        using: velocityTarget,
                        midiSource: selectedSource,
                        channel: channel,
                        controller: controller
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self,
                          self.connecting,
                          self.connectionAttempt == attempt else { return }
                    self.connecting = false
                    self.startButton.isEnabled = true
                    self.stopButton.isEnabled = false
                    self.setConfigurationEnabled(true)
                    self.statusField.stringValue = error.localizedDescription
                }
            }
        }
    }

    @objc private func stopListening() {
        if connecting {
            connectionAttempt += 1
            connecting = false
            clearPendingMIDIUpdate()
            resetValueDisplay()
            statusField.stringValue = "Stopped"
            startButton.isEnabled = true
            stopButton.isEnabled = false
            setConfigurationEnabled(true)
            return
        }
        guard listening else { return }
        connectionAttempt += 1
        listening = false
        pendingUpdateLock.lock()
        activeMIDISession = nil
        initialControllerValue = nil
        faderMovementObserved = false
        pendingCCDisplayValue = nil
        pendingUpdateLock.unlock()
        if source != 0 {
            MIDIPortDisconnectSource(inputPort, source)
        }
        if inputPort != 0 {
            MIDIPortDispose(inputPort)
        }
        if client != 0 {
            MIDIClientDispose(client)
        }
        source = 0
        inputPort = 0
        client = 0
        target = nil
        resetValueDisplay()
        statusField.stringValue = "Stopped"
        startButton.isEnabled = true
        stopButton.isEnabled = false
        setConfigurationEnabled(true)
    }

    private func connectToMIDI(
        using velocityTarget: LogicVelocity,
        midiSource: MIDIInputSource,
        channel: Int,
        controller: Int
    ) {
        do {
            let expectedChannel = UInt8(channel - 1)
            let expectedController = UInt8(controller)
            let session = connectionAttempt
            var newClient = MIDIClientRef()
            let clientStatus = MIDIClientCreateWithBlock("Velocity Fader" as CFString, &newClient) { _ in }
            guard clientStatus == noErr else { throw HelperError.midi(clientStatus) }

            var newPort = MIDIPortRef()
            let portStatus = MIDIInputPortCreateWithBlock(
                newClient,
                "Velocity Fader Input" as CFString,
                &newPort
            ) { [weak self, velocityTarget = velocityTarget] packetList, _ in
                var packet = packetList.pointee.packet
                for _ in 0..<packetList.pointee.numPackets {
                    let bytes = withUnsafeBytes(of: packet.data) { Array($0.prefix(Int(packet.length))) }
                    if bytes.count >= 3, bytes[0] & 0xF0 == 0xB0,
                       bytes[0] & 0x0F == expectedChannel,
                       bytes[1] == expectedController {
                        self?.enqueueMIDIValue(
                            bytes[2],
                            target: velocityTarget,
                            session: session
                        )
                    }
                    packet = MIDIPacketNext(&packet).pointee
                }
            }
            guard portStatus == noErr else {
                MIDIClientDispose(newClient)
                throw HelperError.midi(portStatus)
            }

            let connectStatus = MIDIPortConnectSource(newPort, midiSource.endpoint, nil)
            guard connectStatus == noErr else {
                MIDIPortDispose(newPort)
                MIDIClientDispose(newClient)
                throw HelperError.midi(connectStatus)
            }

            target = velocityTarget
            client = newClient
            inputPort = newPort
            source = midiSource.endpoint
            connecting = false
            listening = true
            pendingUpdateLock.lock()
            activeMIDISession = session
            initialControllerValue = nil
            faderMovementObserved = false
            pendingUpdateLock.unlock()
            listeningStatusMessage =
                "Listening to \(midiSource.name) — ch \(channel), CC \(controller)"
            statusField.stringValue = "\(listeningStatusMessage); move fader to begin"
            startButton.isEnabled = false
            stopButton.isEnabled = true
        } catch {
            connecting = false
            startButton.isEnabled = true
            stopButton.isEnabled = false
            setConfigurationEnabled(true)
            statusField.stringValue = error.localizedDescription
        }
    }

    private func setConfigurationEnabled(_ enabled: Bool) {
        midiSourceSelector.isEnabled = enabled && !midiSources.isEmpty
        channelSelector.isEnabled = enabled
        controllerSelector.isEnabled = enabled
        refreshMIDISourcesButton.isEnabled = enabled
    }

    @objc private func refreshMIDISources() {
        let selectedIndex = midiSourceSelector?.indexOfSelectedItem ?? -1
        let previousUniqueID = midiSources.indices.contains(selectedIndex)
            ? midiSources[selectedIndex].uniqueID
            : nil
        let endpoints = (0..<Int(MIDIGetNumberOfSources()))
            .map { MIDIGetSource($0) }
            .filter { $0 != 0 }

        midiSources = endpoints.map { endpoint in
            var uniqueID: Int32 = 0
            if MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &uniqueID) != noErr {
                uniqueID = Int32(truncatingIfNeeded: endpoint)
            }
            return MIDIInputSource(
                endpoint: endpoint,
                uniqueID: uniqueID,
                name: midiName(endpoint)
            )
        }

        midiSourceSelector.removeAllItems()
        if midiSources.isEmpty {
            midiSourceSelector.addItem(withTitle: "No MIDI inputs found")
            midiSourceSelector.isEnabled = false
            startButton?.isEnabled = false
            statusField?.stringValue = "Connect a MIDI device, then refresh the list."
            return
        }

        midiSourceSelector.addItems(withTitles: midiSources.map(\.name))
        if let previousUniqueID,
           let previousIndex = midiSources.firstIndex(where: { $0.uniqueID == previousUniqueID }) {
            midiSourceSelector.selectItem(at: previousIndex)
        } else {
            midiSourceSelector.selectItem(at: 0)
        }
        midiSourceSelector.isEnabled = !listening && !connecting
        startButton?.isEnabled = !listening && !connecting
        if !listening && !connecting {
            statusField?.stringValue = "Stopped"
        }
    }

    private func enqueueMIDIValue(
        _ value: UInt8,
        target: LogicVelocity,
        session: Int
    ) {
        pendingUpdateLock.lock()
        guard activeMIDISession == session else {
            pendingUpdateLock.unlock()
            return
        }
        latestMIDISequence &+= 1
        let sequence = latestMIDISequence
        let shouldWrite: Bool
        if faderMovementObserved {
            shouldWrite = true
        } else if let initialControllerValue {
            shouldWrite = value != initialControllerValue
            if shouldWrite {
                faderMovementObserved = true
            }
        } else {
            initialControllerValue = value
            shouldWrite = false
        }

        pendingCCDisplayValue = value
        if shouldWrite {
            let update = PendingMIDIUpdate(
                value: value,
                target: target,
                session: session,
                sequence: sequence
            )
            midiUpdateQueue.async { [weak self] in
                self?.writeMIDIValue(update)
            }
        }

        let shouldUpdateDisplay = !ccDisplayScheduled
        if shouldUpdateDisplay {
            ccDisplayScheduled = true
        }
        pendingUpdateLock.unlock()

        if shouldUpdateDisplay {
            DispatchQueue.main.async { [weak self] in
                self?.updateCCInputDisplay()
            }
        }
    }

    private func writeMIDIValue(_ update: PendingMIDIUpdate) {
        guard isActiveMIDISession(update.session) else { return }
        let writeResult = update.target.set(update.value)
        updateMIDIResultDisplay(writeResult, for: update)
    }

    private func updateMIDIResultDisplay(
        _ result: Result<UInt8, VelocityWriteError>,
        for update: PendingMIDIUpdate
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.listening,
                  self.connectionAttempt == update.session,
                  self.isCurrent(update) else { return }
            switch result {
            case .success(let velocity):
                self.resultField.stringValue =
                    "Last request: CC \(update.value) → velocity \(velocity)"
                self.statusField.stringValue = self.listeningStatusMessage
            case .failure(let error):
                self.resultField.stringValue =
                    "Last request: CC \(update.value) → AX rejected"
                self.statusField.stringValue = error.description
            }
        }
    }

    private func isCurrent(_ update: PendingMIDIUpdate) -> Bool {
        pendingUpdateLock.lock()
        defer { pendingUpdateLock.unlock() }
        return activeMIDISession == update.session
            && latestMIDISequence == update.sequence
    }

    private func isActiveMIDISession(_ session: Int) -> Bool {
        pendingUpdateLock.lock()
        defer { pendingUpdateLock.unlock() }
        return activeMIDISession == session
    }

    private func updateCCInputDisplay() {
        pendingUpdateLock.lock()
        let value = pendingCCDisplayValue
        pendingCCDisplayValue = nil
        ccDisplayScheduled = false
        pendingUpdateLock.unlock()

        guard let value else { return }
        inputField.stringValue = "Latest CC input: \(value)"
    }

    private func resetValueDisplay() {
        inputField.stringValue = "Latest CC input: —"
        resultField.stringValue = "Last request: —"
    }

    private func clearPendingMIDIUpdate() {
        pendingUpdateLock.lock()
        activeMIDISession = nil
        initialControllerValue = nil
        faderMovementObserved = false
        pendingCCDisplayValue = nil
        pendingUpdateLock.unlock()
    }
}

private func midiName(_ object: MIDIObjectRef) -> String {
    var name: Unmanaged<CFString>?
    guard MIDIObjectGetStringProperty(object, kMIDIPropertyDisplayName, &name) == noErr,
          let name else {
        return "Unnamed MIDI source"
    }
    return name.takeRetainedValue() as String
}

private let application = NSApplication.shared
application.setActivationPolicy(.regular)
private let delegate = AppDelegate()
application.delegate = delegate
application.run()
