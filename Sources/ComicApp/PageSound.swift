import AVFoundation

/// Dźwięk przewracania kartki – syntezowany w pamięci (szum z obwiednią), bez plików.
@MainActor
enum PageSound {
    private static var players: [AVAudioPlayer] = []
    private static let data: Data = {
        let sr = 22050, n = Int(Double(sr) * 0.32)
        var s = [Int16](repeating: 0, count: n)
        var lp: Float = 0, seed: UInt32 = 12345
        for i in 0..<n {
            seed = seed &* 1664525 &+ 1013904223
            let white = Float(seed >> 8) / Float(1 << 24) * 2 - 1
            lp += (white - lp) * 0.55                      // lekko stłumiony szum
            let t = Float(i) / Float(n)
            let env = min(t / 0.08, 1) * pow(1 - t, 2.2)    // szybki atak, miękkie wygaszenie
            let swish = 0.6 + 0.4 * sin(t * 18)             // delikatny „szelest”
            s[i] = Int16(max(-1, min(1, (white * 0.35 + lp * 0.9) * env * swish * 0.55)) * 32000)
        }
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + n * 2); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(sr); u32(sr * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(n * 2)
        s.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        return d
    }()
    static func play() {
        players.removeAll { !$0.isPlaying }
        guard let p = try? AVAudioPlayer(data: data) else { return }
        p.volume = 0.7; p.play(); players.append(p)
    }
}
