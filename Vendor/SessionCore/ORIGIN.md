# Token Lens session reader

The parser, indexing and localization crates and protocol data in this folder come from [Agent HUD 0.7.19](https://github.com/jazzenchen/agent-hud-open/tree/v0.7.19) by the Agent HUD contributors, revision a62f40bf073f99b929b5e4122705250a39fe0599. Their Apache License 2.0 and upstream notices are retained. See LICENSE in this folder, or AgentHUD-LICENSE.txt in the app resources.

Token Lens packages a reduced Cargo workspace, a regenerated lockfile and a new src/lens adapter with local path discovery adapted from the upstream platform module. The adapter exposes only local queries via the C ABI. The macOS workspace, notification panels and controls are built in SwiftUI and AppKit. No Agent HUD executable, communication channel, account or separate installation is required.

Run ./build.sh from the Token Lens root with the macOS 26+ SDK and Rust 1.90+ or set LENS_CORE_LIB to a trusted, locally built liblens_sessions.dylib. Set LENS_TEST_CORE to the absolute path of that library for the in-process integration test.
