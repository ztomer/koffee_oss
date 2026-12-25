# Agent guidelines for Koffee

Read [ARCHITECTURE.md](ARCHITECTURE.md) for how the app is built and [CONTRIBUTING.md](CONTRIBUTING.md) for
the rules a change follows; [ROADMAP.md](ROADMAP.md) holds the open work and the rulings in force.

- Run `xcodegen generate` after adding or removing a file: the project is generated, not in git.
- `./test.sh` runs every test; `./test.sh -only-testing:KoffeeTests/<Class>` runs one class.
- Look at a surface without the app on screen:
  `KOFFEE_RENDER=dashboard KOFFEE_RENDER_OUT=out.png <path to the built Koffee executable>`
  (`notifications`, `menubar` and `smallestWindow` too).
- Never point a test, a render or an experiment at the user's own database. Tests and renders get one in
  memory by themselves.
- Find the cause before changing code. The app's trace goes to `/tmp/koffee.log` through `debugLog()`;
  a bare `print` is refused by the gate.
