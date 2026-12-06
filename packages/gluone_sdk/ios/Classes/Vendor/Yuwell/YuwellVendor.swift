import Foundation

// Yuwell AT5 vendor layer for the Glu-One SDK. Everything Yuwell-specific on iOS lives in this folder:
// the codec and algorithm adapters below, the Objective-C bridge (YuwellBridge) and the SDK headers.
// The rest of the SDK talks to the sensor only through CgmCodec and CgmAlgorithmPort (CgmCore.swift).

// MARK: - Adapters (via the Objective-C bridge)

final class YuwellCodec: CgmCodec {
    /// AT5 pushes are 19 bytes when they carry electrode voltages; series replies use the same format.
    var voltageMode = true

    private func nums(_ v: [Int]) -> [NSNumber] { v.map { NSNumber(value: $0) } }

    private func point(_ d: [String: NSNumber]) -> CgmRawPoint? {
        guard let id = d["id"]?.intValue else { return nil }
        return CgmRawPoint(glucoseId: id, iw: d["iw"]?.floatValue ?? 0, ib: d["ib"]?.floatValue ?? 0, t: d["t"]?.floatValue ?? 0, bytes: Data())
    }

    func ack() -> Data { YuwellBridge.ack() }
    func setDateRequest() -> Data { YuwellBridge.setDateRequest() }
    func setDateOk(_ r: Data) -> Bool { YuwellBridge.setDateOk(r) }
    func setIdRequest(_ a: [Int], _ b: [Int]) -> Data { YuwellBridge.setIdRequest(nums(a), nums(b)) }
    func setIdResponse(_ r: Data, _ a: [Int]) -> Int { YuwellBridge.setIdResponse(r, nums(a)) }
    func querySsnRequest() -> Data { YuwellBridge.querySsnRequest() }
    func querySsnResponse(_ r: Data, _ kCipher: Int) -> String? { YuwellBridge.querySsnResponse(r, kCipher) }
    func setParamsRequest(k: Float, r: Float, kCipher: Int, authId: String) -> Data {
        YuwellBridge.setParamsRequest(k: k, r: r, kCipher: kCipher, authId: authId)
    }
    func setParamsOk(_ r: Data, _ kCipher: Int) -> Bool { YuwellBridge.setParamsOk(r, kCipher) }
    func initRequest() -> Data { YuwellBridge.sensorInitRequest() }
    func initOk(_ r: Data) -> Bool { YuwellBridge.sensorInitOk(r) }
    func lowPowerRequest() -> Data { YuwellBridge.lowPowerRequest() }
    func lowPowerOk(_ r: Data) -> Bool { YuwellBridge.lowPowerOk(r) }
    func checkIdRequest(_ b: [Int]) -> Data { YuwellBridge.checkIdRequest(nums(b)) }
    func checkIdOk(_ r: Data) -> Bool { YuwellBridge.checkIdOk(r) }
    func resetRequest() -> Data { YuwellBridge.resetRequest() }
    func pullRequest(from: Int, count: Int) -> Data { YuwellBridge.pullRequest(from: from, count: count) }

    func parsePush(_ d: Data, _ kCipher: Int) -> CgmRawPoint? {
        voltageMode = d.count == 19
        guard let m = YuwellBridge.parsePush(d, kCipher), let p = point(m) else { return nil }
        return CgmRawPoint(glucoseId: p.glucoseId, iw: p.iw, ib: p.ib, t: p.t, bytes: d)
    }

    func parseSeries(_ d: Data, _ kCipher: Int) -> [CgmRawPoint]? {
        guard let list = YuwellBridge.parseSeries(d, kCipher, voltage: voltageMode) else { return nil }
        return list.compactMap { point($0) }
    }

    func unbindRequest(_ authId: String) -> Data { YuwellBridge.unbindRequest(authId) }
    func unbindOk(_ r: Data) -> Bool { YuwellBridge.unbindOk(r) }

    func verify(_ advertisement: [String: Any]) -> (name: String, isBound: Bool)? {
        guard let m = YuwellBridge.verifyAdvertisement(advertisement), let name = m["name"] as? String else { return nil }
        return (name, (m["isBound"] as? NSNumber)?.boolValue ?? false)
    }
}

final class YuwellAlgorithm: CgmAlgorithmPort {
    func decodeSsn(_ ssn: String) -> CgmSsnInfo? {
        guard let m = YuwellBridge.decodeSsn(ssn), let k = m["k"]?.floatValue, k > 0 else { return nil }
        return CgmSsnInfo(ssn: ssn, k: k, r: m["r"]?.floatValue ?? 0)
    }

    func incremental(_ p: CgmRawPoint, sensor: CgmSensor, timeMs: Int64) -> CgmAlgoOutcome {
        map(YuwellBridge.latestGlucose(id: Int32(p.glucoseId), iw: p.iw, ib: p.ib, t: p.t, k: sensor.k, r: sensor.r,
                                      timeMs: timeMs, name: sensor.name), allowNeedsFull: true)
    }

    func full(_ points: [CgmRawPoint], sensor: CgmSensor, startTimeMs: Int64) -> CgmAlgoOutcome {
        guard let last = points.last else { return .dataError }
        let r = YuwellBridge.fullGlucose(id: Int32(last.glucoseId),
                                        iws: points.map { NSNumber(value: $0.iw) },
                                        ibs: points.map { NSNumber(value: $0.ib) },
                                        ts: points.map { NSNumber(value: $0.t) },
                                        k: sensor.k, r: sensor.r, startMs: startTimeMs, name: sensor.name)
        return map(r, allowNeedsFull: false)
    }

    func version() -> String { YuwellBridge.algorithmVersion() }

    private func map(_ m: [String: NSNumber]?, allowNeedsFull: Bool) -> CgmAlgoOutcome {
        guard let m = m else { return .failed }
        let err = m["error"]?.intValue ?? 0
        if err == CgmErrorId.algorithmData { return allowNeedsFull ? .needsFull : .dataError }
        if err == CgmErrorId.data { return .dataError }
        return .ok(CgmGlucoseResult(mgdl: m["mgdl"]?.intValue ?? 0, trend: m["trend"]?.intValue ?? CgmTrendId.none, errorCode: err))
    }
}

