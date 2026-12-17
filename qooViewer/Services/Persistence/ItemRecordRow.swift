import Foundation
import SwiftData

/// 項目ごとの居場所の手がかりの記録(`ItemRecord` の値の型。2026-12-15、DB 操作の共通部品化の段 6 ―― docs/plans/db-stage6-identity-records-plan-2026-12-15.md)。
/// 欄の意味はモデルのコメントのとおり。読み書きするのは同定の窓口 `ItemRecords` だけで、機能はこの型を見ない(`BookRowAnchors` と鍵の文字列だけ)。
///
/// 本の鍵(`RecordRow`)も自前の id も持たない。鍵(`key`)の重なりは `ItemRecords` が 1 か所で防ぎ、鍵と iノードは窓口の欄の索引
/// (`Records.rows(_:where:equals:)`)で引く(以前はモデルの `#Index` と `#Predicate` の取得)。
nonisolated struct ItemRecordRow: Equatable {
    var key: String
    var spelling: String
    var bookmarkData: Data?
    var inodeNumber: Int64?
    var volumeDeviceNumber: Int64?
    var volumeUUID: String?
    var mountVolume: String?
    var owners: String
    var updatedAt: Date

    /// 新しい記録(モデルの init と同じ既定: 札は無し、更新日は今)。
    init(key: String, spelling: String) {
        self.key = key
        self.spelling = spelling
        owners = ","
        updatedAt = Date()
    }

    /// inode とデバイス番号が揃っているときだけ識別子として返す(行の列と同じ決まり)。
    var fileNodeIdentifier: FileNodeIdentifier? {
        get {
            guard let inodeNumber, let volumeDeviceNumber else { return nil }
            return FileNodeIdentifier(inodeNumber: inodeNumber, volumeDeviceNumber: volumeDeviceNumber, volumeUUID: volumeUUID)
        }
        set {
            inodeNumber = newValue?.inodeNumber
            volumeDeviceNumber = newValue?.volumeDeviceNumber
            volumeUUID = newValue?.volumeUUID
        }
    }
}

nonisolated extension ItemRecordRow: StoredRow, UnownedRow {
    typealias Model = ItemRecord

    init(model: ItemRecord) {
        key = model.key
        spelling = model.spelling
        bookmarkData = model.bookmarkData
        inodeNumber = model.inodeNumber
        volumeDeviceNumber = model.volumeDeviceNumber
        volumeUUID = model.volumeUUID
        mountVolume = model.mountVolume
        owners = model.owners
        updatedAt = model.updatedAt
    }

    func makeModel() -> ItemRecord {
        ItemRecord(key: key, spelling: spelling)
    }

    func write(to model: ItemRecord, changedFrom old: ItemRecordRow?) {
        if old?.key != key { model.key = key }
        if old?.spelling != spelling { model.spelling = spelling }
        if old == nil || old?.bookmarkData != bookmarkData { model.bookmarkData = bookmarkData }
        if old == nil || old?.inodeNumber != inodeNumber { model.inodeNumber = inodeNumber }
        if old == nil || old?.volumeDeviceNumber != volumeDeviceNumber { model.volumeDeviceNumber = volumeDeviceNumber }
        if old == nil || old?.volumeUUID != volumeUUID { model.volumeUUID = volumeUUID }
        if old == nil || old?.mountVolume != mountVolume { model.mountVolume = mountVolume }
        if old?.owners != owners { model.owners = owners }
        if old?.updatedAt != updatedAt { model.updatedAt = updatedAt }
    }
}
