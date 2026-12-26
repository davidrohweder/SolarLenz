# SolarLenz

An iPhone app for exploring the Solar System and what lies beyond it in 2D, 3D and AR, by touch or by talking.

- **Explore**: a live map with five steps, from the inner planets to the universe. Planets are where they are today, and time can be moved from 1800 to 2050.
- **World pages**: a globe to turn, named places, figures beside Earth's, three reading levels, a cut through the inside, moons, missions and sources.
- **Lens**: drag a glass circle over a world to see inside it or its temperature.
- **AR**: the Solar System on a table, one world in the room, a walk at true scale, or the names of what is in the real sky.
- **Talk**: tap Ask, or hold a finger on anything and ask about it. It understands follow-ups such as "and Mars?" and answers only from the app's own content, with the source.
- **Learn**: guided journeys, quizzes, history and sky events.

## Put it on an iPhone

You need a Mac with Xcode 26 or later and an iPhone on iOS 26 or later.

1. Open `SolarLenz.xcodeproj` in Xcode.
2. Connect the iPhone with a cable, unlock it and tap **Trust** if it asks.
3. If Xcode says the Metal Toolchain is missing, let it download it (or run `xcodebuild -downloadComponent MetalToolchain` in Terminal). This is needed once.
4. At the top of the Xcode window, choose the iPhone as the place to run.
5. Press the play button. The first time, Xcode may ask you to sign in with your Apple Account and pick your team under **Signing & Capabilities**.
6. If the phone asks for Developer Mode, turn it on in **Settings > Privacy & Security > Developer Mode**, restart, and press play again.
7. If the phone says the developer isn't trusted, open **Settings > General > VPN & Device Management** and trust your account.

AR, the microphone, vibration and the real speed of the 3D views can only be judged on a phone.

## How it is built

| Folder | What is in it |
|---|---|
| `SolarLenz/Core`, `Content` | One `Explorer` that knows what is on screen, orbits, search and the content files |
| `SolarLenz/Scene`, `Explore`, `World`, `Room` | The 3D scene, the maps, world pages and AR |
| `SolarLenz/Voice` | Hearing, understanding, answering and speaking |
| `SolarLenz/Learn`, `Atlas`, `Settings`, `Siri` | Journeys, quizzes, lists, settings and shortcuts |
| `Resources/Content` | Facts, lessons and questions as JSON, each with its sources |
| `Resources/Media` | Pictures, maps, models and sounds. `CREDITS.md` lists where each came from |
| `tools` | Scripts that write the Xcode project and the Milky Way's glow, and take screenshots |

After adding a build setting or a target, change `tools/make_project.py` and run it. New Swift files are picked up without that.

Tests: `SolarLenzTests` covers the orbits, the content files, the sky and 151 spoken questions. `SolarLenzUITests` walks through the main screens. Every push runs them on a Mac at GitHub.

The previous version of the app is in the history before version 2.0.
