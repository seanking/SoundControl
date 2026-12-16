import AppKit

// `SoundControl --list` prints the outputs and exits; handy for debugging device detection.
if CommandLine.arguments.contains("--list") {
    let audio = AudioDeviceManager()
    for (index, output) in audio.outputs.enumerated() {
        let marker = output.id == audio.currentID ? "*" : " "
        print("\(marker) \(index + 1). \(output.name) [\(output.subtitle)] \(output.symbolName)")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
