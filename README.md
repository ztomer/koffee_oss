# Koffee

A macOS app that tracks the caffeine you drink, shows how much is still in you, and says when to stop so
you can sleep. SwiftUI and GRDB; Apple silicon, macOS 26 or newer.

## Build

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
`Koffee.xcodeproj` is generated from `project.yml` and is not in git, so generate it first and again
whenever a file is added or removed.

```bash
xcodegen generate
open Koffee.xcodeproj   # run the Koffee scheme
./test.sh               # generate the project and run every test
```

`./test.sh` takes any `xcodebuild` argument, such as `-only-testing:KoffeeTests/DoseStoreTests`.

## Where things are

```
Koffee/
├── App/             Entry point, and the offscreen renderer (RenderHarness)
├── Data/            AppState, the caffeine curve, GRDB records and repositories
├── Domain/          Cutoff and caffeine-free rules, the clock, constants
├── Services/        Menu bar, the clock behind the figures, reminders
├── UI/              SwiftUI views
└── beverages.json   The drink catalogue
KoffeeTests/         Every test, the liquid's included
LiquidContainer/     The package that draws and moves the coffee in the tank
tools/               The gate and the release
```

[ARCHITECTURE.md](ARCHITECTURE.md) says how the parts fit, [CONTRIBUTING.md](CONTRIBUTING.md) how to change
them, and [ROADMAP.md](ROADMAP.md) what is still open.

## Tools

| Command | What it does |
|---------|--------------|
| `tools/gate.sh --full` | The gate a push runs: structure, lint, tests, coverage, greyscale, shipped architectures. It needs the author's private gate library, so it runs only on their machine; `./test.sh` needs nothing |
| `tools/greyscale_gate.sh` | No two states may differ in colour alone |
| `tools/arch_gate.sh` | Builds Release and checks it ships only the architectures `project.yml` declares |
| `tools/capture_ui.sh DIR` | Draws every surface to a PNG without opening a window |
| `tools/ship_release.sh X.Y.Z` | Cuts a release |
