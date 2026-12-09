import CoreNFC
import Foundation
import UIKit

// MARK: - Supporting Types

enum NFCError: Error, LocalizedError {
    case unavailable
    case invalidData
    case scanCancelled
    case sessionTimeout
    
    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "NFC is not available on this device"
        case .invalidData:
            return "Invalid NFC tag data"
        case .scanCancelled:
            return "NFC scan was cancelled"
        case .sessionTimeout:
            return "NFC scan timed out"
        }
    }
}

struct NFCScanFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - NFCManager

@Observable
class NFCManager: NSObject {
    // Public properties
    private(set) var isScanning = false
    /// The last scanned tag's id, or `SpinTag.blankId` for a blank / non-Sonex
    /// tag (the caller asks the server for a new id, SNX-85).
    private(set) var scannedTagHash: String? {
        didSet { if let scannedTagHash { finishScan(.success(scannedTagHash)) } }
    }
    /// What the last scan found (id and whether it already holds the https link).
    private(set) var scannedTag: SpinTag.Contents?
    private(set) var lastError: String? {
        didSet { if let lastError { finishScan(.failure(NFCScanFailure(message: lastError))) } }
    }

    /// Pending `scanTagId()` call, resumed by the first tag ID or error.
    private var scanContinuation: CheckedContinuation<String, Error>?
    
    // Private properties
    private var session: NFCReaderSession?
    private var isWritingMode = false
    private var pendingWriteTagHash: String?
    private var pendingURLToWrite: String?
    private var writeCompletion: ((Result<Void, Error>) -> Void)?

    /// One-hold "link" mode (owner report, Nov 21): read the tag, check it,
    /// and write it in the same NFC session. Two back-to-back sessions (scan,
    /// then write) failed: the write session started while iOS was still
    /// dismissing the scan sheet, was cancelled as busy, and never prompted.
    ///
    /// 🐞 BUG-47 (Nov 21): the first version stored the caller's async check
    /// as a closure and ran it from a CoreNFC callback. With approachable
    /// concurrency the stored closure changed calling convention on the way,
    /// so the tag ID reached the database check corrupted and the app crashed
    /// (EXC_BAD_ACCESS in checkNFCTagRegistration). Now nothing async is
    /// stored: the read and the write are two continuations, and the check
    /// runs in `linkTag` itself while the tag stays connected.
    @ObservationIgnored private var linkReadContinuation: CheckedContinuation<SpinTag.Contents, Error>?
    @ObservationIgnored private var linkWriteContinuation: CheckedContinuation<Void, Error>?
    @ObservationIgnored private var linkTarget: (tag: NFCNDEFTag, session: NFCNDEFReaderSession, contents: SpinTag.Contents, tagId: String?)?
    private var isLinking = false
    
    // Computed property to check availability dynamically
    var isAvailable: Bool {
        return NFCNDEFReaderSession.readingAvailable
    }
    
    // Debug method to get detailed availability information
    func getAvailabilityInfo() -> String {
        var info = "NFC Availability Debug Info:\n"
        info += "• NFCNDEFReaderSession.readingAvailable: \(NFCNDEFReaderSession.readingAvailable)\n"
        
        #if targetEnvironment(simulator)
        info += "• Running in Simulator: true (NFC not supported)\n"
        #else
        info += "• Running in Simulator: false\n"
        #endif
        
        // Check device capabilities
        info += "• Device Model: \(UIDevice.current.model)\n"
        info += "• System Version: \(UIDevice.current.systemVersion)\n"
        
        // Get specific device info
        let deviceName = UIDevice.current.name
        info += "• Device Name: \(deviceName)\n"
        
        // Check iOS version compatibility
        if #available(iOS 11.0, *) {
            info += "• iOS 11+ Support: ✅\n"
        } else {
            info += "• iOS 11+ Support: ❌ (iOS 11+ required for NFC)\n"
        }
        
        // Check if running on physical device with NFC capability
        if !NFCNDEFReaderSession.readingAvailable {
            info += "\n⚠️ Possible Issues:\n"
            #if targetEnvironment(simulator)
            info += "  - Simulator doesn't support NFC\n"
            #endif
            info += "  - Device may not support NFC (iPhone 7+ required)\n"
            info += "  - Missing NFC entitlements in project\n"
            info += "  - Missing NFCReaderUsageDescription in Info.plist\n"
            info += "  - App not signed with proper provisioning profile\n"
            info += "  - NFC may be disabled in device settings\n"
        } else {
            info += "\n✅ NFC appears to be available\n"
            info += "\n🔧 Troubleshooting Tips:\n"
            info += "  - Hold iPhone close to tag (within 1-2 inches)\n"
            info += "  - Make sure NFC tag is NDEF compatible\n"
            info += "  - Try different NFC tags if available\n"
            info += "  - Ensure tag is not damaged or corrupted\n"
            info += "  - Check if tag is locked or read-only\n"
            info += "  - Verify tag has sufficient power/antenna\n"
            info += "  - Try repositioning the tag during scan\n"
        }
        
        return info
    }
    
    // Method to check if this is a simulator
    var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }
    
    override init() {
        super.init()
        performInitialDiagnostics()
    }
    
    private func performInitialDiagnostics() {
        print("🔍 NFCManager: Performing initial diagnostics...")
        print(getAvailabilityInfo())
        
        // Additional runtime checks
        if NFCNDEFReaderSession.readingAvailable {
            print("✅ NFC is available - ready for scanning")
        } else {
            print("❌ NFC is not available")
        }
    }
    
    // Method to test NFC session creation without actually starting
    func testNFCSessionCreation() -> Bool {
        guard NFCNDEFReaderSession.readingAvailable else {
            print("❌ Cannot create NFC session - NFC not available")
            return false
        }
        
        do {
            let testSession = NFCNDEFReaderSession(
                delegate: self,
                queue: .main,
                invalidateAfterFirstRead: true
            )
            testSession.alertMessage = "Test session"
            print("✅ NFC session creation test successful")
            return true
        } catch {
            print("❌ NFC session creation failed: \(error)")
            return false
        }
    }
    
    
    func startScanning() {
        print("🔍 NFCManager: Starting scan...")
        
        guard NFCNDEFReaderSession.readingAvailable else {
            print("❌ NFC not available")
            lastError = NFCError.unavailable.localizedDescription
            return
        }
        
        guard !isScanning else { 
            print("⚠️ Already scanning, ignoring request")
            return 
        }
        
        print("✅ NFC available, initializing session...")
        
        lastError = nil
        scannedTagHash = nil
        isScanning = true
        
        // Create session with proper configuration
        session = NFCNDEFReaderSession(
            delegate: self,
            queue: .main, // this class is main-actor isolated
            invalidateAfterFirstRead: false  // Set to false to handle blank tags properly
        )
        
        session?.alertMessage = "Hold your iPhone near an NFC tag to scan it."
        
        print("📱 Starting NFC session...")
        session?.begin()
        
        // Add timeout monitoring
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if self.isScanning {
                print("⏰ NFC scan timeout after 30 seconds")
                self.stopScanning()
                self.lastError = NFCError.sessionTimeout.localizedDescription
            }
        }
    }
    
    /// Scans one tag and returns its ID: the linked record's ID for a Sonex
    /// tag, a fresh ID for a blank tag (see `SpinTag`). Throws on cancel,
    /// timeout or a read error.
    @MainActor
    func scanTagId() async throws -> String {
        guard isAvailable else { throw NFCError.unavailable }
        finishScan(.failure(NFCError.scanCancelled))   // never leave an older caller hanging
        return try await withCheckedThrowingContinuation { continuation in
            scanContinuation = continuation
            startScanning()
            if !isScanning { finishScan(.failure(NFCScanFailure(message: lastError ?? "NFC isn't available."))) }
        }
    }

    private func finishScan(_ result: Result<String, Error>) {
        guard let continuation = scanContinuation else { return }
        scanContinuation = nil
        continuation.resume(with: result)
    }

    func stopScanning() {
        print("🛑 NFCManager: Stopping scan...")
        session?.invalidate()
        finishWrite(.failure(NFCError.scanCancelled))   // resolve, don't drop, a waiting caller
        failLink(NFCError.scanCancelled)
        isScanning = false
        isWritingMode = false
        pendingWriteTagHash = nil
        pendingURLToWrite = nil
        print("✅ NFCManager: Scan stopped")
    }
    
    /// Writes a Sonex URL to an NFC tag
    func writeURL(_ url: String, to tagHash: String) async throws {
        guard isAvailable else {
            throw NFCError.unavailable
        }
        
        return try await withCheckedThrowingContinuation { continuation in
            print("📝 NFCManager: Starting URL write for tag \(tagHash)")
            
            // Store the write parameters
            pendingURLToWrite = url
            pendingWriteTagHash = tagHash
            writeCompletion = { result in
                continuation.resume(with: result)
            }
            
            // Start the writing session
            startWritingSession()
        }
    }
    
    /// Reads a tag and passes what it holds to `resolve`, which checks it
    /// (throw to refuse, e.g. linked to another record) and returns the tag id
    /// to link: the tag's own id, or a new server-issued one for a blank tag
    /// (SNX-85). The https link is then written, unless the tag already holds
    /// it (pre-encoded tags may be locked). All while the tag is held once.
    /// `resolve` runs right here on the main actor; it is never stored.
    @MainActor
    func linkTag(resolve: (SpinTag.Contents) async throws -> String) async throws -> String {
        guard isAvailable else { throw NFCError.unavailable }
        guard !isScanning, !isLinking else { throw NFCScanFailure(message: "An NFC scan is already running.") }

        let contents = try await readTagForLink()
        let tagId: String
        do {
            tagId = try await resolve(contents)
        } catch {
            cancelLink(message: error.localizedDescription)
            throw error
        }
        if contents.isCurrentFormat && contents.id == tagId {
            linkTarget?.session.alertMessage = "Linked!"
            linkTarget?.session.invalidate()
            linkTarget = nil
            isLinking = false
            isScanning = false
        } else {
            linkTarget?.tagId = tagId
            try await writeLinkedTag()
        }
        return tagId
    }

    /// Step 1: open a session, wait for a writable tag, return its ID. The
    /// tag stays connected (and the sheet open) for step 2.
    @MainActor
    private func readTagForLink() async throws -> SpinTag.Contents {
        try await withCheckedThrowingContinuation { continuation in
            linkReadContinuation = continuation
            linkTarget = nil
            lastError = nil
            isLinking = true
            isScanning = true
            // Callbacks on the main queue: this class is main-actor isolated.
            session = NFCNDEFReaderSession(delegate: self, queue: .main, invalidateAfterFirstRead: false)
            session?.alertMessage = "Hold your iPhone near the Spin Tag to link it to this record."
            session?.begin()
        }
    }

    /// Step 2: write the Sonex URL to the tag read in step 1.
    @MainActor
    private func writeLinkedTag() async throws {
        // The sheet was closed (cancel / timeout) while the tag was being checked.
        guard let target = linkTarget, let tagId = target.tagId else { throw NFCError.scanCancelled }
        guard let payload = NFCNDEFPayload.wellKnownTypeURIPayload(string: SpinTag.url(for: tagId)) else {
            cancelLink(message: "Couldn't create the tag link")
            throw NFCError.invalidData
        }
        target.session.alertMessage = "Writing…"
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            linkWriteContinuation = continuation
            target.tag.writeNDEF(NFCNDEFMessage(records: [payload])) { [weak self] error in
                guard let self else { return }
                if let error {
                    target.session.invalidate(errorMessage: "Write failed")
                    self.failLink(error)
                } else {
                    target.session.alertMessage = "Tagged!"
                    target.session.invalidate()
                    self.linkTarget = nil
                    self.isLinking = false
                    self.isScanning = false
                    let pending = self.linkWriteContinuation
                    self.linkWriteContinuation = nil
                    pending?.resume()
                }
            }
        }
    }

    /// Ends a link with an error shown on the NFC sheet.
    private func cancelLink(message: String) {
        linkTarget?.session.invalidate(errorMessage: message)
        failLink(NFCScanFailure(message: message))
    }

    /// Resolves whatever link step is waiting, exactly once.
    private func failLink(_ error: Error) {
        let read = linkReadContinuation, write = linkWriteContinuation
        linkReadContinuation = nil
        linkWriteContinuation = nil
        linkTarget = nil
        if isLinking { isScanning = false }
        isLinking = false
        read?.resume(throwing: error)
        write?.resume(throwing: error)
    }

    /// Resolves a pending write call exactly once.
    private func finishWrite(_ result: Result<Void, Error>) {
        guard let completion = writeCompletion else { return }
        writeCompletion = nil
        pendingURLToWrite = nil
        pendingWriteTagHash = nil
        isWritingMode = false
        isScanning = false
        completion(result)
    }

    private func startWritingSession() {
        print("📝 Starting NFC writing session...")
        
        lastError = nil
        scannedTagHash = nil
        isScanning = true
        isWritingMode = true
        
        // Create session for writing
        session = NFCNDEFReaderSession(
            delegate: self,
            queue: .main,
            invalidateAfterFirstRead: false
        )
        
        session?.alertMessage = "Hold your iPhone near the NFC tag to write the Sonex URL."
        session?.begin()
        
        print("📱 NFC writing session started...")
    }
    
    /// Publishes a scan result. A blank or non-Sonex tag reads as
    /// `SpinTag.blankId`; the caller gets a real id from the server.
    private func deliverScan(_ contents: SpinTag.Contents) {
        scannedTag = contents
        isScanning = false
        lastError = nil
        scannedTagHash = contents.id ?? SpinTag.blankId
    }
    
    // MARK: - Writing Functions
    
    /// Writes a Sonex tag with the provided hash and write-locks it
    func writeSonexTag(tagHash: String) {
        print("🔄 NFCManager: Starting Sonex tag write with hash: \(tagHash)")
        
        guard NFCNDEFReaderSession.readingAvailable else {
            print("❌ NFC not available for writing")
            lastError = NFCError.unavailable.localizedDescription
            return
        }
        
        guard !isScanning else {
            print("⚠️ Already scanning, ignoring write request")
            return
        }
        
        print("✅ NFC available, initializing write session...")
        
        lastError = nil
        isScanning = true
        
        // Create session for writing
        session = NFCNDEFReaderSession(
            delegate: self,
            queue: .main,
            invalidateAfterFirstRead: false
        )
        
        session?.alertMessage = "Hold your iPhone near an NFC tag to write Sonex data."
        
        // Store the tag hash for writing
        self.pendingWriteTagHash = tagHash
        self.isWritingMode = true
        
        print("📱 Starting NFC write session...")
        session?.begin()
        
        // Add timeout monitoring
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if self.isScanning {
                print("⏰ NFC write timeout after 30 seconds")
                self.stopScanning()
                self.lastError = NFCError.sessionTimeout.localizedDescription
            }
        }
    }
    
    private func createSonexNDEFMessage(tagHash: String) -> NFCNDEFMessage {
        // Create a text record with the Sonex tag hash
        let sonexPayload = "sonex://tag/\(tagHash)".data(using: .utf8) ?? Data()
        
        // Create NDEF record with Sonex URI scheme
        let uriRecord = NFCNDEFPayload(
            format: .absoluteURI,
            type: "U".data(using: .utf8) ?? Data(),
            identifier: Data(),
            payload: sonexPayload
        )
        
        // Create additional text record for identification
        let textPayload = "\u{02}enSonex Spin Tag: \(tagHash)".data(using: .utf8) ?? Data()
        let textRecord = NFCNDEFPayload(
            format: .nfcWellKnown,
            type: "T".data(using: .utf8) ?? Data(),
            identifier: Data(),
            payload: textPayload
        )
        
        return NFCNDEFMessage(records: [uriRecord, textRecord])
    }
    
    private func writeNDEFAndLockTag(_ tag: NFCNDEFTag, message: NFCNDEFMessage, session: NFCNDEFReaderSession) {
        print("📝 Writing NDEF message to tag...")
        
        tag.writeNDEF(message) { error in
            if let error = error {
                print("❌ Failed to write NDEF message: \(error)")
                DispatchQueue.main.async {
                    self.lastError = "Failed to write tag: \(error.localizedDescription)"
                    self.isScanning = false
                    self.isWritingMode = false
                }
                session.invalidate(errorMessage: "Write failed")
                return
            }
            
            print("✅ NDEF message written successfully")
            session.alertMessage = "Data written, now locking tag..."
            
            // Now write-lock the tag
            self.lockTag(tag, session: session)
        }
    }
    
    private func lockTag(_ tag: NFCNDEFTag, session: NFCNDEFReaderSession) {
        print("🔒 Write-locking the tag...")
        
        tag.writeLock { error in
            if let error = error {
                print("❌ Failed to lock tag: \(error)")
                DispatchQueue.main.async {
                    self.lastError = "Failed to lock tag: \(error.localizedDescription)"
                    self.isScanning = false
                    self.isWritingMode = false
                }
                session.invalidate(errorMessage: "Lock failed")
                return
            }
            
            print("🔒✅ Tag write-locked successfully")
            
            DispatchQueue.main.async {
                self.scannedTagHash = self.pendingWriteTagHash
                self.isScanning = false
                self.isWritingMode = false
                self.pendingWriteTagHash = nil
                self.lastError = nil
            }
            
            session.alertMessage = "Sonex tag created and locked successfully!"
            session.invalidate()
        }
    }
}

// MARK: - NFCNDEFReaderSessionDelegate

extension NFCManager: NFCNDEFReaderSessionDelegate {
    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        print("📡 NFC Session invalidated with error: \(error)")
        
        DispatchQueue.main.async {
            // A late callback from an earlier session must not touch the
            // session that replaced it.
            guard self.session == nil || self.session === session else { return }
            self.isScanning = false
            defer { self.finishScan(.failure(NFCError.scanCancelled)) }   // no-op if already finished

            // Never leave a write or link caller waiting (it showed an endless
            // spinner when the session was cancelled or the system was busy).
            let reason: Error = {
                if let code = (error as? NFCReaderError)?.code,
                   code == .readerSessionInvalidationErrorUserCanceled { return NFCError.scanCancelled }
                if let code = (error as? NFCReaderError)?.code,
                   code == .readerSessionInvalidationErrorSessionTimeout { return NFCError.sessionTimeout }
                return error
            }()
            self.finishWrite(.failure(reason))
            self.failLink(reason)
            
            if let nfcError = error as? NFCReaderError {
                print("🔍 NFC Error Code: \(nfcError.code.rawValue)")
                switch nfcError.code {
                case .readerSessionInvalidationErrorUserCanceled:
                    print("👤 User cancelled scan")
                    self.lastError = NFCError.scanCancelled.localizedDescription
                case .readerSessionInvalidationErrorSessionTimeout:
                    print("⏰ Session timed out")
                    self.lastError = NFCError.sessionTimeout.localizedDescription
                case .readerSessionInvalidationErrorSystemIsBusy:
                    print("⚠️ System is busy")
                    self.lastError = "NFC system is busy, please try again"
                case .readerSessionInvalidationErrorFirstNDEFTagRead:
                    print("✅ First NDEF tag read (success)")
                    // This is actually success, don't treat as error
                    return
                default:
                    print("❌ Other NFC error: \(nfcError.localizedDescription)")
                    self.lastError = error.localizedDescription
                }
            } else {
                print("❌ Non-NFC error: \(error.localizedDescription)")
                self.lastError = error.localizedDescription
            }
        }
    }
    
    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        print("🎯 NFC Tag detected! Messages count: \(messages.count)")
        
        guard let message = messages.first else {
            print("❌ No valid message found in detected tags")
            DispatchQueue.main.async {
                self.lastError = NFCError.invalidData.localizedDescription
                self.isScanning = false
            }
            session.invalidate(errorMessage: "Invalid tag data")
            return
        }
        
        print("📄 Processing message with \(message.records.count) records")
        
        // Log each record for debugging
        for (index, record) in message.records.enumerated() {
            print("  Record \(index):")
            print("    Type: \(record.type)")
            print("    Type Name Format: \(record.typeNameFormat.rawValue)")
            print("    Identifier: \(record.identifier)")
            print("    Payload length: \(record.payload.count) bytes")
        }
        
        let contents = SpinTag.contents(of: message)
        DispatchQueue.main.async { self.deliverScan(contents) }
        
        session.alertMessage = "Tag detected successfully!"
        // Note: For didDetectNDEFs, session auto-invalidates if invalidateAfterFirstRead is true
    }
    
    // Additional delegate method for detecting tags without NDEF data
    func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [NFCNDEFTag]) {
        print("🏷️ NFC Tags detected: \(tags.count)")
        
        guard let tag = tags.first else { 
            session.invalidate(errorMessage: "No valid tag found")
            return 
        }
        
        // Connect to tag and try to read
        session.connect(to: tag) { (error) in
            if let error = error {
                print("❌ Failed to connect to tag: \(error)")
                session.alertMessage = "Failed to connect to tag"
                session.invalidate(errorMessage: "Connection failed")
                return
            }
            
            print("🔗 Connected to NFC tag")
            
            if self.isLinking {
                self.handleLinkMode(tag: tag, session: session)
                return
            }

            // Check if we're in writing mode
            if self.isWritingMode {
                self.handleWriteMode(tag: tag, session: session)
                return
            }
            
            // Query NDEF status for reading
            tag.queryNDEFStatus { (ndefStatus, capacity, error) in
                if let error = error {
                    print("❌ NDEF query error: \(error)")
                    session.alertMessage = "Failed to read tag"
                    session.invalidate(errorMessage: "Tag read failed")
                    return
                }
                
                print("📊 NDEF Status: \(ndefStatus.rawValue), Capacity: \(capacity)")
                
                switch ndefStatus {
                case .notSupported:
                    print("⚠️ Tag does not support NDEF")
                    session.alertMessage = "Tag type not supported"
                    session.invalidate(errorMessage: "Unsupported tag type")
                case .readOnly, .readWrite:
                    // Try to read NDEF message
                    tag.readNDEF { (message, error) in
                        if let error = error {
                            print("❌ NDEF read error: \(error)")
                            // Generate hash from tag availability even if no NDEF data
                            DispatchQueue.main.async { self.deliverScan(.blank) }
                            session.alertMessage = "Blank tag detected"
                            session.invalidate() // FIXED: Properly dismiss session
                            return
                        }
                        
                        if let message = message {
                            print("📖 Successfully read NDEF message")
                            let contents = SpinTag.contents(of: message)
                            DispatchQueue.main.async { self.deliverScan(contents) }
                            session.alertMessage = "Tag read successfully!"
                            session.invalidate() // FIXED: Properly dismiss session
                        } else {
                            print("📝 Empty NDEF message")
                            DispatchQueue.main.async { self.deliverScan(.blank) }
                            session.alertMessage = "Empty tag detected"
                            session.invalidate() // FIXED: Properly dismiss session
                        }
                    }
                default:
                    print("⚠️ Unknown NDEF status: \(ndefStatus)")
                    session.invalidate(errorMessage: "Unknown tag status")
                }
            }
        }
    }
    
    /// Link step 1 on the tag: check it can be written, read its ID, and
    /// hand it back while staying connected for the write.
    private func handleLinkMode(tag: NFCNDEFTag, session: NFCNDEFReaderSession) {
        tag.queryNDEFStatus { [weak self] status, _, error in
            guard let self else { return }
            if let error {
                session.invalidate(errorMessage: "Couldn't read the tag")
                return self.failLink(error)
            }
            guard status == .readWrite || status == .readOnly else {
                let message = "This tag type isn't supported."
                session.invalidate(errorMessage: message)
                return self.failLink(NFCScanFailure(message: message))
            }
            tag.readNDEF { [weak self] message, _ in
                guard let self, let pending = self.linkReadContinuation else { return }
                let contents = SpinTag.contents(of: message)
                // A locked tag can only be linked if it already holds a Sonex
                // https link (a supplier's pre-encoded, locked tag, SNX-86).
                if status == .readOnly && !contents.isCurrentFormat {
                    let text = "This tag is locked and can't be written."
                    session.invalidate(errorMessage: text)
                    return self.failLink(NFCScanFailure(message: text))
                }
                session.alertMessage = "Checking tag…"
                self.linkTarget = (tag, session, contents, nil)
                self.linkReadContinuation = nil
                pending.resume(returning: contents)
            }
        }
    }

    private func handleWriteMode(tag: NFCNDEFTag, session: NFCNDEFReaderSession) {
        guard let urlToWrite = pendingURLToWrite else {
            print("❌ No pending URL to write")
            session.invalidate(errorMessage: "Write configuration error")
            DispatchQueue.main.async {
                self.finishWrite(.failure(NFCError.invalidData))
                self.isWritingMode = false
                self.isScanning = false
            }
            return
        }
        
        // Query NDEF status before writing
        tag.queryNDEFStatus { (ndefStatus, capacity, error) in
            if let error = error {
                print("❌ NDEF query error during write: \(error)")
                DispatchQueue.main.async {
                    self.lastError = "Failed to query tag: \(error.localizedDescription)"
                    self.isScanning = false
                    self.isWritingMode = false
                }
                session.invalidate(errorMessage: "Tag query failed")
                return
            }
            
            print("📊 Write Mode - NDEF Status: \(ndefStatus.rawValue), Capacity: \(capacity)")
            
            switch ndefStatus {
            case .notSupported:
                print("❌ Tag does not support NDEF writing")
                DispatchQueue.main.async {
                    self.lastError = "Tag does not support NDEF"
                    self.finishWrite(.failure(NFCError.unavailable))
                    self.isScanning = false
                    self.isWritingMode = false
                }
                session.invalidate(errorMessage: "Tag type not supported for writing")
                
            case .readOnly:
                print("❌ Tag is read-only, cannot write")
                DispatchQueue.main.async {
                    self.lastError = "Tag is read-only"
                    self.finishWrite(.failure(NFCError.unavailable))
                    self.isScanning = false
                    self.isWritingMode = false
                }
                session.invalidate(errorMessage: "Tag is read-only")
                
            case .readWrite:
                print("✅ Tag is writable, proceeding with URL write")
                self.writeURLToTag(tag, url: urlToWrite, session: session)
                
            @unknown default:
                print("⚠️ Unknown NDEF status during write: \(ndefStatus)")
                DispatchQueue.main.async {
                    self.lastError = "Unknown tag status"
                    self.finishWrite(.failure(NFCError.unavailable))
                    self.isScanning = false
                    self.isWritingMode = false
                }
                session.invalidate(errorMessage: "Unknown tag status")
            }
        }
    }
    
    private func writeURLToTag(_ tag: NFCNDEFTag, url: String, session: NFCNDEFReaderSession) {
        // Create URL record
        guard let urlRecord = NFCNDEFPayload.wellKnownTypeURIPayload(string: url) else {
            print("❌ Failed to create URL record")
            DispatchQueue.main.async {
                self.lastError = "Failed to create URL record"
                self.finishWrite(.failure(NFCError.invalidData))
                self.isScanning = false
                self.isWritingMode = false
            }
            session.invalidate(errorMessage: "URL creation failed")
            return
        }
        
        // Create NDEF message with the URL record
        let message = NFCNDEFMessage(records: [urlRecord])
        
        // Write the message to the tag
        tag.writeNDEF(message) { error in
            if let error = error {
                print("❌ Failed to write URL to tag: \(error)")
                DispatchQueue.main.async {
                    self.lastError = "Write failed: \(error.localizedDescription)"
                    self.finishWrite(.failure(error))
                    self.isScanning = false
                    self.isWritingMode = false
                }
                session.invalidate(errorMessage: "Write failed")
                return
            }
            
            print("✅ Successfully wrote URL to NFC tag")
            DispatchQueue.main.async {
                self.finishWrite(.success(()))
                self.isScanning = false
                self.isWritingMode = false
                self.pendingURLToWrite = nil
                self.pendingWriteTagHash = nil
                self.writeCompletion = nil
            }
            
            session.alertMessage = "URL written successfully!"
            session.invalidate()
        }
    }
}

