import AVFoundation
import CoreAudio
import FlutterMacOS
import NaturalLanguage
import Speech

/// Implements the same call-audio channel as Android.
final class MacCallAudio {
  private let channel: FlutterMethodChannel
  private var reading: MacCallReading?
  private var callTone: AVAudioPlayer?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "hobcrew/call_audio", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(false)
        return
      }
      switch call.method {
      case "microphonePermission":
        AVCaptureDevice.requestAccess(for: .audio) { granted in
          DispatchQueue.main.async { result(granted) }
        }
      case "outputStatus":
        result(Self.outputStatus())
      case "identifySpeechLanguages":
        let phrases = call.arguments as? [String] ?? []
        result(phrases.map { phrase -> Any in
          let recognizer = NLLanguageRecognizer()
          recognizer.processString(String(phrase.prefix(600)))
          if let match = recognizer.languageHypotheses(withMaximum: 1).first,
            match.value >= 0.75
          {
            return match.key.rawValue
          }
          return NSNull()
        })
      case "startCallTone":
        self.callTone?.stop()
        self.callTone = nil
        guard let args = call.arguments as? [String: Any],
          let data = args["data"] as? FlutterStandardTypedData,
          let player = try? AVAudioPlayer(data: data.data), player.play()
        else {
          result(nil)
          return
        }
        self.callTone = player
        result(Int(ceil(player.duration * 1000)))
      case "stopCallTone":
        self.callTone?.stop()
        self.callTone = nil
        result(nil)
      case "read":
        guard self.reading == nil,
          let args = call.arguments as? [String: Any],
          let id = args["id"] as? Int,
          let text = args["text"] as? String, !text.isEmpty,
          let locale = args["locale"] as? String,
          let pause = args["pauseMs"] as? Int,
          let voice = (args["speechLocale"] as? String).flatMap({
            AVSpeechSynthesisVoice(language: $0)
          }) ?? AVSpeechSynthesisVoice(language: locale)
        else {
          result(false)
          return
        }
        let reading = MacCallReading(
          text: text, locale: locale, voice: voice, pause: Double(pause) / 1000,
          captureInput: args["captureInput"] as? Bool ?? true,
          emit: { [weak self] event, fields in
            var args = fields
            args["id"] = id
            self?.channel.invokeMethod(event, arguments: args)
          },
          finish: { [weak self] value in
            self?.reading = nil
            result(value)
          })
        self.reading = reading
        reading.start()
      case "setInputEnabled":
        if let enabled = call.arguments as? Bool {
          self.reading?.setInputEnabled(enabled)
        }
        result(nil)
      case "stop":
        self.reading?.finish(true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func outputStatus() -> String {
    var device = AudioDeviceID(kAudioObjectUnknown)
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout.size(ofValue: device))
    guard AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
    ) == noErr, device != kAudioObjectUnknown else { return "unavailable" }

    let main = kAudioObjectPropertyElementMain
    if outputProperty(device, kAudioDevicePropertyMute, main, initial: UInt32(0)) == 1 ||
       outputProperty(device, kAudioDevicePropertyVolumeScalar, main, initial: Float32(1)) == 0 {
      return "muted"
    }

    // Some devices expose output gain only per channel. External hardware may
    // expose neither property, so treat an unknown gain as potentially audible.
    address.mSelector = kAudioDevicePropertyStreamConfiguration
    address.mScope = kAudioDevicePropertyScopeOutput
    guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
          size >= MemoryLayout<AudioBufferList>.size else { return "ready" }
    let storage = UnsafeMutableRawPointer.allocate(
      byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { storage.deallocate() }
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, storage) == noErr
    else { return "ready" }
    let buffers = UnsafeMutableAudioBufferListPointer(
      storage.assumingMemoryBound(to: AudioBufferList.self))
    let channels = buffers.reduce(UInt32(0)) { $0 + $1.mNumberChannels }
    guard channels > 0 else { return "unavailable" }
    let silent = (1...channels).allSatisfy { channel in
      outputProperty(device, kAudioDevicePropertyMute, channel, initial: UInt32(0)) == 1 ||
      outputProperty(device, kAudioDevicePropertyVolumeScalar, channel, initial: Float32(1)) == 0
    }
    return silent ? "muted" : "ready"
  }

  private static func outputProperty<T>(
    _ device: AudioDeviceID, _ selector: AudioObjectPropertySelector,
    _ element: AudioObjectPropertyElement, initial: T
  ) -> T? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutableBytes(of: &value) { buffer in
      AudioObjectGetPropertyData(device, &address, 0, nil, &size, buffer.baseAddress!)
    } == noErr ? value : nil
  }

  deinit {
    channel.setMethodCallHandler(nil)
    reading?.finish(true)
  }
}

/// All state and graph changes are on the main queue. Tap buffers are copied
/// before leaving the audio callback, and only the active reader uses them.
final class MacCallReading: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
  typealias Event = (String, [String: Any]) -> Void

  private let text: String
  private let locale: String
  private let voice: AVSpeechSynthesisVoice
  private let pause: TimeInterval
  private let emit: Event
  private let completion: (Any) -> Void
  private let synthesizer = AVSpeechSynthesizer()
  private var engine = AVAudioEngine()
  private let player = AVAudioPlayerNode()
  private var outputFormat: AVAudioFormat?
  private var converter: AVAudioConverter?
  private var recognizer: SFSpeechRecognizer?
  private var recognition: SFSpeechRecognitionTask?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var microphoneTap: UUID?
  private var inputMuted: Bool
  private var playbackTap = false
  private var preRoll: [AVAudioPCMBuffer] = []
  private var gate = MacCallSpeechGate()
  private var queued = 0
  private var synthesisDone = false
  private var interrupted = false
  private var closed = false
  private var captureFinished = false
  private var timeout: DispatchWorkItem?

  init(
    text: String, locale: String, voice: AVSpeechSynthesisVoice, pause: TimeInterval,
    captureInput: Bool, emit: @escaping Event, finish: @escaping (Any) -> Void
  ) {
    self.text = text
    self.locale = locale
    self.voice = voice
    self.pause = pause
    self.emit = emit
    completion = finish
    inputMuted = !captureInput
    super.init()
  }

  func start() {
    scheduleTimeout(5) { $0.finish(false) }
    synthesizer.delegate = self
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    synthesizer.write(utterance, toBufferCallback: { [weak self] buffer in
      guard let pcm = buffer as? AVAudioPCMBuffer else { return }
      // Some macOS voices send a one-frame silence marker instead of zero.
      let complete = pcm.frameLength <= 1
      let copy = complete ? nil : MacCallPCM.copy(pcm)
      DispatchQueue.main.async {
        guard let self, !self.closed, !self.interrupted else { return }
        if complete {
          self.synthesisDone = true
          self.finishPlaybackIfDrained()
        } else if let copy {
          self.enqueue(copy)
        }
      }
    })
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.closed, !self.interrupted else { return }
      self.synthesisDone = true
      self.finishPlaybackIfDrained()
    }
  }

  private func setupMicrophone() {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
      SFSpeechRecognizer.authorizationStatus() == .authorized,
      let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
      recognizer.isAvailable
    else { return }

    let input = engine.inputNode
    do {
      // The rendered speech uses this same engine's output as the echo reference.
      try input.setVoiceProcessingEnabled(true)
    } catch {
      return
    }
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      try? input.setVoiceProcessingEnabled(false)
      return
    }

    self.recognizer = recognizer
    input.isVoiceProcessingInputMuted = inputMuted
    if !inputMuted { installMicrophoneTap() }
  }

  private func installMicrophoneTap() {
    let input = engine.inputNode
    guard microphoneTap == nil, input.isVoiceProcessingEnabled else { return }
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { return }

    let tap = UUID()
    microphoneTap = tap
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] pcm, _ in
      guard let copy = MacCallPCM.copy(pcm) else { return }
      let rms = MacCallPCM.rms(copy)
      DispatchQueue.main.async { [weak self] in
        guard let self, self.microphoneTap == tap else { return }
        self.capture(copy, rms: rms)
      }
    }
  }

  private func startPlayer(for format: AVAudioFormat) throws {
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] pcm, _ in
      let level = MacCallPCM.level(MacCallPCM.rms(pcm))
      DispatchQueue.main.async {
        guard let self, !self.closed, !self.interrupted else { return }
        self.emit("playbackLevel", ["value": level])
      }
    }
    playbackTap = true
    try engine.start()
    outputFormat = format
    player.play()
    emit("monitoring", ["active": microphoneTap != nil])
    scheduleTimeout(120) {
      $0.finish(FlutterError(code: "playback", message: nil, details: nil))
    }
  }

  private func preparePlayer(for format: AVAudioFormat) throws {
    // Voice processing must be configured before this engine starts. Keep
    // muted input silent at the audio unit, with no tap or recognition task.
    setupMicrophone()
    do {
      try startPlayer(for: format)
    } catch {
      // Sound output still works on routes that refuse the duplex graph.
      guard recognizer != nil else { throw error }
      stopEngine()
      engine.detach(player)
      engine = AVAudioEngine()
      recognizer = nil
      try startPlayer(for: format)
    }
  }

  private func enqueue(_ pcm: AVAudioPCMBuffer) {
    if outputFormat == nil {
      guard let format = AVAudioFormat(
        standardFormatWithSampleRate: pcm.format.sampleRate, channels: pcm.format.channelCount)
      else {
        finish(false)
        return
      }
      do {
        try preparePlayer(for: format)
      } catch {
        finish(false)
        return
      }
    }
    guard let outputFormat else { return }
    let output: AVAudioPCMBuffer
    if pcm.format == outputFormat {
      output = pcm
    } else {
      guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: pcm.frameLength)
      else { return }
      if converter?.inputFormat != pcm.format {
        converter = AVAudioConverter(from: pcm.format, to: outputFormat)
      }
      guard let converter else {
        finish(FlutterError(code: "playback", message: nil, details: nil))
        return
      }
      do {
        try converter.convert(to: converted, from: pcm)
      } catch {
        finish(FlutterError(code: "playback", message: nil, details: nil))
        return
      }
      output = converted
    }

    queued += 1
    player.scheduleBuffer(output, completionCallbackType: .dataPlayedBack) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self, !self.closed, !self.interrupted else { return }
        self.queued -= 1
        self.finishPlaybackIfDrained()
      }
    }
  }

  private func finishPlaybackIfDrained() {
    if synthesisDone && queued == 0 {
      finish(outputFormat != nil)
    }
  }

  private func capture(_ pcm: AVAudioPCMBuffer, rms: Double) {
    guard !closed, !inputMuted, !captureFinished else { return }
    let duration = Double(pcm.frameLength) / pcm.format.sampleRate
    if !interrupted {
      // Retain the onset while the voice gate distinguishes speech from clicks.
      preRoll.append(pcm)
      let limit = max(1, Int(ceil(0.32 / duration)))
      if preRoll.count > limit { preRoll.removeFirst(preRoll.count - limit) }
      if gate.detectOnset(rms: rms, duration: duration) {
        beginRecognition()
      }
    } else {
      request?.append(pcm)
    }
    if interrupted {
      emit("level", ["value": MacCallPCM.level(rms)])
      if gate.reachedPause(rms: rms, duration: duration, pause: pause) {
        endCapture()
      }
    }
  }

  private func beginRecognition() {
    guard let recognizer, recognizer.isAvailable else {
      removeMicrophone()
      emit("monitoring", ["active": false])
      return
    }
    interrupted = true
    player.stop()
    synthesizer.stopSpeaking(at: .immediate)
    emit("playbackLevel", ["value": 0.0])
    emit("speech", [:])

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.taskHint = .dictation
    if recognizer.supportsOnDeviceRecognition {
      request.requiresOnDeviceRecognition = true
    }
    self.request = request
    recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
      DispatchQueue.main.async {
        guard let self, !self.closed else { return }
        if let result {
          let words = result.bestTranscription.formattedString
          if self.isNewSpeech(words) {
            self.emit(result.isFinal ? "words" : "partialWords", ["text": words])
          }
          if result.isFinal {
            self.finish(true)
            return
          }
        }
        if error != nil { self.finish(true) }
      }
    }
    preRoll.forEach { request.append($0) }
    preRoll.removeAll()
    scheduleTimeout(47) { $0.endCapture() }
  }

  private func endCapture() {
    guard !captureFinished else { return }
    captureFinished = true
    removeMicrophone()
    emit("level", ["value": 0.0])
    request?.endAudio()
    scheduleTimeout(3.5) { $0.finish(true) }
  }

  private func isNewSpeech(_ words: String) -> Bool {
    let candidate = MacCallPCM.normalized(words)
    let reply = MacCallPCM.normalized(text)
    guard !candidate.isEmpty, candidate != reply else { return false }
    // A longer verbatim fragment can still be leakage on some audio routes.
    return candidate.split(separator: " ").count < 3 || !(" " + reply + " ").contains(" " + candidate + " ")
  }

  private func scheduleTimeout(_ seconds: TimeInterval, action: @escaping (MacCallReading) -> Void) {
    timeout?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self, !self.closed else { return }
      action(self)
    }
    timeout = item
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
  }

  private func removeMicrophone() {
    if microphoneTap != nil {
      engine.inputNode.removeTap(onBus: 0)
      microphoneTap = nil
    }
    preRoll.removeAll()
  }

  private func stopEngine() {
    if player.engine != nil { player.stop() }
    engine.stop()
    removeMicrophone()
    if playbackTap {
      engine.mainMixerNode.removeTap(onBus: 0)
      playbackTap = false
    }
  }

  func setInputEnabled(_ enabled: Bool) {
    guard !closed, inputMuted == enabled else { return }
    inputMuted = !enabled
    if interrupted {
      if !enabled { finish(true) }
      return
    }
    guard recognizer != nil else { return }
    if enabled {
      gate = MacCallSpeechGate()
      installMicrophoneTap()
      engine.inputNode.isVoiceProcessingInputMuted = microphoneTap == nil
    } else {
      engine.inputNode.isVoiceProcessingInputMuted = true
      removeMicrophone()
    }
    emit("monitoring", ["active": microphoneTap != nil])
  }

  func finish(_ result: Any) {
    guard !closed else { return }
    closed = true
    timeout?.cancel()
    synthesizer.stopSpeaking(at: .immediate)
    stopEngine()
    if !captureFinished { request?.endAudio() }
    recognition?.cancel()
    request = nil
    recognition = nil
    completion(result)
  }
}

struct MacCallSpeechGate {
  private var noise = 0.003
  private var onset: TimeInterval = 0
  private var silence: TimeInterval = 0

  private func isVoiced(_ rms: Double) -> Bool { rms >= max(0.012, noise * 3.2) }

  mutating func detectOnset(rms: Double, duration: TimeInterval) -> Bool {
    if isVoiced(rms) {
      onset += duration
    } else {
      onset = 0
      noise += (rms - noise) * 0.05
    }
    return onset >= 0.08
  }

  mutating func reachedPause(rms: Double, duration: TimeInterval, pause: TimeInterval) -> Bool {
    silence = isVoiced(rms) ? 0 : silence + duration
    return silence >= pause
  }
}

enum MacCallPCM {
  static func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    guard source.frameLength > 0,
      let dest = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength)
    else { return nil }
    dest.frameLength = source.frameLength
    let input = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
    let output = UnsafeMutableAudioBufferListPointer(dest.mutableAudioBufferList)
    for (from, to) in zip(input, output) {
      if let sourceData = from.mData, let destData = to.mData {
        memcpy(destData, sourceData, Int(min(from.mDataByteSize, to.mDataByteSize)))
      }
    }
    return dest
  }

  static func rms(_ buffer: AVAudioPCMBuffer) -> Double {
    let frames = Int(buffer.frameLength)
    guard frames > 0 else { return 0 }
    let stride = buffer.stride
    var squares = 0.0
    if let float = buffer.floatChannelData?.pointee {
      for frame in 0..<frames {
        let value = Double(float[frame * stride])
        squares += value * value
      }
    } else if let int = buffer.int16ChannelData?.pointee {
      for frame in 0..<frames {
        let value = Double(int[frame * stride]) / 32768
        squares += value * value
      }
    }
    return sqrt(squares / Double(frames))
  }

  static func level(_ rms: Double) -> Double {
    guard rms.isFinite, rms > 0 else { return 0 }
    return min(1, max(0, (20 * log10(rms) + 52) / 37))
  }

  static func normalized(_ words: String) -> String {
    words.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
  }
}
