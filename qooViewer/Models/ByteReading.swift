nonisolated extension RandomAccessCollection<UInt8> where Index == Int {
    /// 先頭から `offset` バイト目の `length` バイト(1〜8)を符号なし整数として読む。範囲に収まらなければ nil。
    func unsigned(at offset: Int, length: Int, bigEndian: Bool) -> UInt64? {
        guard offset >= 0, length > 0, length <= 8, offset <= count - length else { return nil }
        var value: UInt64 = 0
        for index in 0..<length {
            value = (value << 8) | UInt64(self[startIndex + offset + (bigEndian ? index : length - 1 - index)])
        }
        return value
    }

    /// 先頭から `offset` バイト目に `needle` が並んでいるか。
    func hasBytes(_ needle: some Sequence<UInt8>, at offset: Int) -> Bool {
        (0...count).contains(offset) && dropFirst(offset).starts(with: needle)
    }
}
