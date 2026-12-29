# Lichtblick desired view v1

XGC Core requests a layout, camera target, projection and open workspace
surfaces through the control service. The launcher holds this view in memory.
Pages read the current view when they connect and receive subsequent changes.
Only the control service accepts writes.

## The document

```json
{"layoutId":"camera-ar","followRobot":"uav1","perspective":true,
 "visibleSurfaces":["3d-tools","topics"]}
```

The first four fields are optional on input and always present on output.
An omitted field becomes `null`, leaving that choice to the page. The optional
`viewpoint` command appears only when supplied. Unknown fields are rejected.

| Field | Value |
| --- | --- |
| `layoutId` | identity of a layout in the managed layouts, 1..256 characters without control characters |
| `followRobot` | robot identifier, `[A-Za-z_][A-Za-z0-9_]{0,126}`; the page follows the frame `xgc/robots/<robot>/base_link` that every robot publishes |
| `perspective` | `true` perspective, `false` orthographic |
| `visibleSurfaces` | distinct embed surfaces that are open, any of `3d-tools`, `obstacle-scene`, `panel-settings`, `alerts`, `topics`, `layouts`, `variables`, `panel-controls`; at most one of the four left-sidebar surfaces (`panel-settings`, `alerts`, `topics`, `layouts`); `[]` closes everything |
| `viewpoint` | an object with exactly two keys, `id` (a target below) and `transition` (`smooth` or `instant`) |

## Choosing a viewpoint

For a launcher advertising `viewpoint.v1`, `GET /v1/viewpoints` returns
`{"items":[{"id":"world","label":"World"},…]}`. The world entry comes first,
followed by up to 256 declared robots. Use the returned ID, such as
`xgc/robots/uav1/base_link`, to select the robot. The reserved ID
`restore` requests a deferred camera view from the panel and is absent from
the menu. The panel leaves the camera alone if it has no valid deferred view.

Omit `viewpoint` to send no selection. A null command, extra command keys,
an unknown target, an unsupported transition or a non-null `followRobot`
together with `viewpoint` yields HTTP 400 (`invalid_argument`).

## Stating the view (control service)

- `GET /v1/view` returns the current `{revision, view}`.
- `PUT /v1/view` replaces the complete view. The response includes
  `{revision, view, unchanged}`. Omitted fields do not carry over.
- The optional `expectedRevision` must be a decimal string matching
  `^(0|[1-9][0-9]*)$`. Numbers, null and strings such as `"01"` yield HTTP 400
  (`invalid_argument`). Writes are serialized. The launcher checks this
  precondition before comparing views or applying a selection. A mismatch
  yields HTTP 409 (`conflict`) and changes nothing, even for equal views.

Each launcher process starts at revision `"0"` with the four nullable fields
set to null and no `viewpoint`. The first accepted write, even `{"view":{}}`,
advances to `"1"`. Thereafter the launcher compares normalized views with
surfaces in table order. An equal view without a command returns
`unchanged: true` and emits no event. A changed view or **any explicit
viewpoint selection** advances the revision by one, returns `unchanged: false`
and emits a view event. This lets the operator reselect a target after
manually moving the camera.

For example, at revision `"7"` the following request advances to `"8"`.

```json
{"expectedRevision":"7","view":{"viewpoint":{"id":"world","transition":"instant"}}}
```

Repeating that request with `"7"` conflicts. Selecting the same target again
with `"8"` advances to `"9"`. Omitting the precondition also repeats the command.

A restart discards both the desired view and its revision. Core should read
the new launcher's state and restate the desired view. Revision numbers may
repeat across launcher instances. A startup restore can use
`"expectedRevision":"0"` to avoid overriding an earlier manual selection.

## Reading the view (pages)

Both routes are same-origin GET routes of the launcher, under the public URL
prefix, and follow the Origin rules of the page gateway (a declared Origin
must be allowed; a same-origin read without one is judged by its Referer).

- `GET xgc2/view` returns the current `{revision, view}` with `Cache-Control: no-store`.
- `GET xgc2/view/events` is a server-sent event stream. It starts with the
  current state, then sends one `view` event per change; `id` is the revision.
  A reconnecting page that sends the last revision it saw in `Last-Event-ID`
  receives no repeat when it is current. A heartbeat comment keeps idle streams
  open; at most 16 streams are open, and a stream whose peer stops reading is
  dropped. The launcher ends the streams when it stops and pages reconnect to
  the next launcher, whose state starts at revision `"0"`.

```
id: 8
event: view
data: {"revision":"8","view":{"layoutId":"camera-ar","followRobot":"uav1","perspective":true,"visibleSurfaces":["3d-tools"]}}
```

## How an embedded page applies a view

Only the embedded workspace (`?xgc2Embed=1`) follows the stream, through its
embedded workspace bridge. It applies each revision once and then leaves the
operator in charge, so a manual camera change is never fought. A repeated
revision is ignored; a new revision applies all of its stated fields again.

1. `layoutId`: the layout is selected if it exists in the managed layouts. A
   layout that does not exist is reported in the log and the rest of the view
   applies to the layout that is shown.
2. `visibleSurfaces`: the surfaces whose state differs are toggled; a sidebar
   shows one item, so selecting the wanted item replaces the open one.
3. After layout selection settles and one navigable native 3D panel is
   available, the bridge sends `viewpoint` once for this revision. Later
   transform or camera updates do not replay it. A successful write confirms
   launcher state only. The camera transition may still be pending.
4. The bridge keeps `followRobot` and `perspective` pending until the panel
   shows each requested value.

Core-driven automatic changes of the view (for example following the robot that
raised an alert) are a design note only: see
[../docs/automatic-view-control.md](../docs/automatic-view-control.md).
