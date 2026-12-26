import os

nonisolated enum Log {
    static let scene = Logger(subsystem: "SolarLenz", category: "scene")
    static let content = Logger(subsystem: "SolarLenz", category: "content")
    static let voice = Logger(subsystem: "SolarLenz", category: "voice")
    static let audio = Logger(subsystem: "SolarLenz", category: "audio")
}
