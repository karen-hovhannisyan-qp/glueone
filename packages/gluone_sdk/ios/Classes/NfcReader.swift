import CoreNFC
import Foundation

/// Reads the AT5 NFC tag: an NDEF Text record such as language "zh" + "a45221041971" (SDK guide §3.2.2.2).
/// Requires the "Near Field Communication Tag Reading" capability (NDEF) and NFCReaderUsageDescription.
final class NfcReader: NSObject, NFCNDEFReaderSessionDelegate {
    private var session: NFCNDEFReaderSession?
    private var completion: ((String?, String?) -> Void)?

    static var isAvailable: Bool { NFCNDEFReaderSession.readingAvailable }

    func read(prompt: String, completion: @escaping (String?, String?) -> Void) {
        guard NFCNDEFReaderSession.readingAvailable else { return completion(nil, "unavailable") }
        cancel()
        self.completion = completion
        let s = NFCNDEFReaderSession(delegate: self, queue: nil, invalidateAfterFirstRead: true)
        s.alertMessage = prompt
        session = s
        s.begin()
    }

    func cancel() {
        let c = completion
        completion = nil
        session?.invalidate()
        session = nil
        if let c = c { DispatchQueue.main.async { c(nil, "cancelled") } }
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        guard session === self.session else { return } // a cancelled session must not complete a newer read
        var text: String?
        outer: for m in messages {
            for r in m.records {
                let (t, _) = r.wellKnownTypeTextPayload()
                if let t = t, !t.isEmpty { text = t; break outer }
                if let raw = Self.decodeRaw(r.payload) { text = raw; break outer }
            }
        }
        finish(text, text == nil ? "empty" : nil)
    }

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        guard session === self.session else { return }
        let code = (error as? NFCReaderError)?.code
        if code == .readerSessionInvalidationErrorFirstNDEFTagRead { return } // normal end after a successful read
        finish(nil, code == .readerSessionInvalidationErrorUserCanceled ? "cancelled" : "read_failed")
    }

    private func finish(_ text: String?, _ error: String?) {
        let c = completion
        completion = nil
        session = nil
        DispatchQueue.main.async { c?(text, error) }
    }

    /// Fallback for non-Text records: same as the demo (strip status byte + language code if present).
    private static func decodeRaw(_ payload: Data) -> String? {
        guard let first = payload.first else { return nil }
        let langLength = Int(first & 0x3F)
        let start = (first < 0x40 && langLength + 1 < payload.count) ? 1 + langLength : 0
        let s = String(data: payload.subdata(in: start..<payload.count), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty == false) ? s : nil
    }
}
