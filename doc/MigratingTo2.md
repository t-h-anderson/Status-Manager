# Migrating to Status Manager 2.0

Version 2.0 uses one registry of named outputs. Status views still observe a
stack. Text writers still receive explicit records. Both share ownership and
finalization through `statusMgr.output.Output`.

Create the stack first, then attach outputs with explicit names:

```matlab
import statusMgr.util.StatusManager
stack = StatusManager.make("Editor");
StatusManager.addPopup("Editor", "Popup", Parent=fig);
StatusManager.addCommandWindow("Editor", "Terminal");
StatusManager.addFileLog("Editor", "Log", LogFolder=logDir);
```

The `PopupParent`, `EnableCommandWindow`, and `LogFolder` options on `make`
are removed. A group creates no outputs automatically. The diagnostics route
still creates a terminal output when it first creates the Default group.

| Previous API | Version 2.0 |
|---|---|
| `get(group, Type="Views")` | `findOutputs(group, Class="statusMgr.internal.view.StatusViewInterface")` |
| `addView(group, view)` | `addOutput(group, "Name", view)` |
| `removeView(group, index)` | `removeOutput(group, "Name")` |
| `findViews(group, ...)` | `findOutputs(group, ...)` |
| `hasView(group, ...)` | `hasOutput(group, "Name")` or a class-filtered `findOutputs` |
| `removeViews(group, ...)` | Remove selected output names explicitly |
| `addViewScoped(group, view, Delete=true)` | `addOutputScoped(group, "Name", view, Owned=true)` |
| `flushWriter`, `checkpointWriter` | `flushOutput`, `checkpointOutput` |
| `closeWriter`, `writerStatistics` | `closeOutput`, `outputStatistics` |
| `internal.BufferedOutputWriter` | `output.FileWriter` |
| `snapshot`, `restore` | Retain and release `isolate()` cleanup |

Factories own their outputs. `addOutput` borrows by default. Removing a
borrowed view disconnects it; removing a borrowed writer leaves its stream
open and its pending records intact. Explicit `closeOutput` closes either
kind of borrowed output without deleting it.

Normal removal, clear and shutdown now flush owned writers. Use
`abortOutput` to discard pending records. Owned outputs are released
immediately, even when a caller retains a group handle. Clear retains stack
handles; shutdown deletes the registered groups' stacks.

`AcceptedRecords` and `AcceptedBytes` replace the former record and byte
counters. `WrittenBytes` and `WriteCount` describe successful batch writes.
Numeric values and text arrays must be formatted into scalar text before
calling `writeData`.

Custom views continue extending the existing view interfaces and bases.
They inherit output lifecycle methods and `LastError`. Custom data writers
extend `statusMgr.output.TextWriter`. Do not publish a logging failure into
the same stack: that can invoke the failing logger again.

Tests should isolate their registry before creating groups, and release
that isolation after cleaning up their own temporary resources:

```matlab
isolation = StatusManager.isolate();
testCase.addTeardown(@() delete(isolation));
```

The previous registry and its active writers stay untouched. Isolation does
not reverse file operations performed by the test.

The build entry point is now at the repository root. Run `buildtool package`
there; packaging depends on source checks and the complete test suite.
