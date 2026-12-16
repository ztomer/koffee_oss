# Contributing to Koffee

The [README](README.md) says how to build and test.

## Rules

**One source of truth.** Everything the app shows comes from its SQLite database through `AppState`. A view
reads `AppState`'s published properties and writes through its methods; it never holds a repository. If a
view needs something `AppState` does not offer, add it there.

```swift
@ObservedObject var appState: AppState   // not @State: that would miss the changes
try appState.addDose(...)                // not doseRepo.add(...)
```

**One write.** Write to the repository and let its observation update the published value. Never append to
the published array as well.

**One model.** Every caffeine figure comes from `calculateCaffeineLevel` and the functions built on it. A
second formula for the same figure is a defect.

**The clock has one door.** Ask `DateHelper.now`, never `Date()`, so a test or a render can pin the time.
Today's doses and plan items are the ones between `DateHelper.startOfDay()` and the next midnight.

**No distinction in colour alone.** Two states also differ in a word, a symbol or a shape.

## Adding to the app

- *A stored type*: a record in `Koffee/Data/Models/`, a migration in `DatabaseManager.makeMigrator()`, a
  repository in `Koffee/Data/Repositories/`, then a property and methods on `AppState`.
- *A view*: a file in `Koffee/UI/Views/`, reached from `MainSplitView.detailContent` or its parent view.
- *Either one*: run `xcodegen generate` afterwards.

## Tests

- Name the test file for the behaviour it holds, and add to the file that already holds it.
- Build the store with `TestDatabase`, which runs the app's own migrations in memory. Never write the schema
  out again in a test.
- Call the app's code. A test that copies a formula or compares a constant with itself holds nothing.
- See a new test fail once, against the fault it is for, before trusting it green.
- A fixed bug keeps the test that caught it.

Files stay under 500 lines.
