import XCTest
@testable import Filchr

final class PtyProtocolTests: XCTestCase {
    func testIdaEVoltaDeUmaMensagem() {
        let f = PtyFrame(.input, Data("ls\r".utf8))
        var dec = PtyFrameCodec.Decoder()
        XCTAssertEqual(dec.feed(PtyFrameCodec.encode(f)), [f])
    }

    func testMensagemPartidaEmPedacosEVariasNumaSo() {
        let a = PtyFrame(.data, Data(repeating: 7, count: 300)), b = PtyFrame(.exit, Data("{}".utf8)), c = PtyFrame(.list)
        let bytes = [a, b, c].map(PtyFrameCodec.encode).reduce(Data(), +)
        var dec = PtyFrameCodec.Decoder()
        var out: [PtyFrame] = []
        for i in stride(from: 0, to: bytes.count, by: 7) { out += dec.feed(bytes[i..<min(i + 7, bytes.count)]) ?? [] }      // 7 bytes por vez
        XCTAssertEqual(out, [a, b, c])
    }

    func testTamanhoInvalidoEhErroDeProtocolo() {
        var d1 = PtyFrameCodec.Decoder()
        XCTAssertNil(d1.feed(Data([0, 0, 0, 0, 1])))                                           // tamanho 0
        var d2 = PtyFrameCodec.Decoder()
        var huge = UInt32(PtyProtocol.maxPayload + 2).bigEndian
        XCTAssertNil(d2.feed(Data(bytes: &huge, count: 4) + Data([1])))                         // acima do limite
        XCTAssertNil(d2.feed(Data([0])))                                                        // e continua falhando
    }

    func testPayloadVazioEJson() {
        var dec = PtyFrameCodec.Decoder()
        let hello = PtyFrame(.hello, json: PtyProtocol.Hello(v: 1))
        let got = dec.feed(PtyFrameCodec.encode(hello) + PtyFrameCodec.encode(PtyFrame(.detach)))
        XCTAssertEqual(got?.first?.decode(PtyProtocol.Hello.self), .init(v: 1))
        XCTAssertEqual(got?.last?.msg, .detach); XCTAssertTrue(got?.last?.payload.isEmpty == true)
        XCTAssertNil(PtyFrame(.hello, Data("nao é json".utf8)).decode(PtyProtocol.Hello.self))
    }

    func testRingGuardaOsUltimosBytes() {
        var r = PtyRing(capacity: 10)
        r.append(Data("abcdef".utf8)); r.append(Data("ghijkl".utf8))
        XCTAssertEqual(String(decoding: r.snapshot, as: UTF8.self), "cdefghijkl")
        XCTAssertEqual(r.count, 10)
        r.append(Data(repeating: 0x78, count: 25))                                   // maior que a capacidade inteira
        XCTAssertEqual(r.snapshot, Data(repeating: 0x78, count: 10))
        var small = PtyRing(capacity: 100); small.append(Data("oi".utf8))
        XCTAssertEqual(String(decoding: small.snapshot, as: UTF8.self), "oi")
    }
}
