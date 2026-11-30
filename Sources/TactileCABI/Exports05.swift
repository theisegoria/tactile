// ABI 0.5 entry points: trigger documents (.tactiletrigger, docs/Formats.md).

public import CTactileHeaders
import Foundation
import Tactile

private func documentCode(_ error: any Error) -> Int32 {
    switch error {
    case TriggerDocument.Failure.unsupportedSchemaVersion:
        return TACTILE_ERR_VERSION.rawValue
    case TriggerDocument.Failure.notFound:
        return TACTILE_ERR_NOT_FOUND.rawValue
    case let e as CocoaError where e.code == .fileReadNoSuchFile || e.code == .fileNoSuchFile:
        return TACTILE_ERR_NOT_FOUND.rawValue
    case is CocoaError:
        return TACTILE_ERR_IO.rawValue
    default:
        return TACTILE_ERR_INVALID_ARGUMENT.rawValue
    }
}

/// Looks up `effectID` (or the first entry) and writes its bytes and side.
private func resolve(_ document: TriggerDocument, _ effectID: UnsafePointer<CChar>?,
                     _ out: UnsafeMutablePointer<tactile_trigger_effect>, _ outSide: UnsafeMutablePointer<Int32>?) -> Int32 {
    do {
        let id = effectID.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: strlen($0)), as: UTF8.self) }
        let entry = try document.entry(id: id)
        let effect = try document.effect(id: entry.id)
        let bytes = effect.bytes
        withUnsafeMutableBytes(of: &out.pointee.bytes) { dst in
            for (i, b) in bytes.enumerated() where i < dst.count { dst[i] = b }
        }
        if let outSide {
            switch entry.side {
            case .left: outSide.pointee = Int32(bitPattern: TACTILE_TRIGGER_LEFT.rawValue)
            case .right: outSide.pointee = Int32(bitPattern: TACTILE_TRIGGER_RIGHT.rawValue)
            case nil: outSide.pointee = -1
            }
        }
        return TACTILE_OK.rawValue
    } catch {
        return documentCode(error)
    }
}

@_cdecl("tactile_trigger_from_document")
public func tactile_trigger_from_document(_ json: UnsafePointer<CChar>?, _ length: Int, _ effectID: UnsafePointer<CChar>?,
                                          _ out: UnsafeMutablePointer<tactile_trigger_effect>?,
                                          _ outSide: UnsafeMutablePointer<Int32>?) -> Int32 {
    guard let json, let out else { return TACTILE_ERR_INVALID_ARGUMENT.rawValue }
    let data = Data(bytes: json, count: length > 0 ? length : strlen(json))
    do {
        return resolve(try TriggerDocument(data: data), effectID, out, outSide)
    } catch {
        return documentCode(error)
    }
}

@_cdecl("tactile_trigger_from_document_file")
public func tactile_trigger_from_document_file(_ path: UnsafePointer<CChar>?, _ effectID: UnsafePointer<CChar>?,
                                               _ out: UnsafeMutablePointer<tactile_trigger_effect>?,
                                               _ outSide: UnsafeMutablePointer<Int32>?) -> Int32 {
    guard let path, let out else { return TACTILE_ERR_INVALID_ARGUMENT.rawValue }
    let p = String(decoding: UnsafeRawBufferPointer(start: path, count: strlen(path)), as: UTF8.self)
    do {
        return resolve(try TriggerDocument(contentsOf: URL(fileURLWithPath: p)), effectID, out, outSide)
    } catch {
        return documentCode(error)
    }
}
