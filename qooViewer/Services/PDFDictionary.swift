import CoreGraphics
import Foundation

/// PDF の辞書・配列から値を取り出す。無い・種類が違うなら nil(CoreGraphics の口は書き込み先を渡す形なので、値で返す形に包む)。
nonisolated enum PDFDictionary {
    static func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<Int8>?
        return CGPDFDictionaryGetName(dictionary, key, &value) ? value.map { String(cString: $0) } : nil
    }

    static func integer(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGPDFInteger? {
        var value: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(dictionary, key, &value) ? value : nil
    }

    static func dictionary(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(dictionary, key, &value) ? value : nil
    }

    static func stream(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGPDFStreamRef? {
        var value: CGPDFStreamRef?
        return CGPDFDictionaryGetStream(dictionary, key, &value) ? value : nil
    }

    static func array(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        return CGPDFDictionaryGetArray(dictionary, key, &value) ? value : nil
    }

    static func name(_ array: CGPDFArrayRef, at index: Int) -> String? {
        var value: UnsafePointer<Int8>?
        return CGPDFArrayGetName(array, index, &value) ? value.map { String(cString: $0) } : nil
    }

    static func stream(_ array: CGPDFArrayRef, at index: Int) -> CGPDFStreamRef? {
        var value: CGPDFStreamRef?
        return CGPDFArrayGetStream(array, index, &value) ? value : nil
    }
}
