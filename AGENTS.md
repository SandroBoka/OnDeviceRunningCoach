# Git workflow

Make a local Git commit as each coherent part of the implementation is complete and checked. Stage only files and changes that belong to that part. Leave all pushes to the user.

## Swift formatting

In app and test code, leave exactly one blank line immediately inside both braces of every `struct`, `class`, `actor` and `extension`. Keep this spacing when running `swift-format`.

In each Swift struct, declare stored properties in this order. Start with property wrappers such as `@State`, `@Binding`, `@Bindable`, `@FocusState` and `@Environment`, then private stored properties, then the remaining stored properties. Leave one blank line between groups.

In SwiftUI, place `body` before all other computed properties, including private ones. Put helper computed properties after `body` and before helper methods. In structs without a `body`, place computed properties after all stored properties.

Leave one blank line between adjacent functions, including short helpers and protocol methods. In SwiftUI, separate sibling sections and components with one blank line in lists, stacks, toolbars and other view builders. Put each view modifier on its own new line directly below the view or preceding modifier. Keep arguments such as `.headline` with their modifier.

Leave exactly one blank line before and after each `guard` statement and each `if` that exits early with `return`, `throw`, `break` or `continue`. Apply this even at the start or end of a block. Adjacent checks share one blank line.

## Project structure

Group Swift files by feature first (`Chat` or `Health`), then by responsibility. Keep views, view models, models, services, persistence, repositories and utilities in their respective feature directories where applicable. Keep Xcode groups in sync with the filesystem. Put feature tests in the matching directory under `PrivateRunningCoachTests`.
