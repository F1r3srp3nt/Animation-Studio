# Formats

There are two formats, and they are kept apart on purpose:

| | Editable project | Runtime package |
| --- | --- | --- |
| Extension | `.animstudio` (folder bundle) | `.hcganim` (folder bundle) |
| Opened by | Animation Studio ⭐ | `AnimationPlayer` in any HCG app |
| Contains | Every scene, all materials, every imported asset, export history | One scene, the materials it uses, and only the assets marked *Include in exported package* |
| Identifier | `format: "hcg.animationstudio.project"`, `schemaVersion: 1` | `format: "hcg.animation.package"`, `formatVersion: 1` |

JSON is UTF-8, written with sorted keys and indentation, and dates are ISO 8601. Vectors are `[x, y, z]`. Colours are sRGB `[r, g, b, a]` with each component from 0 to 1.

## Identifiers

Every project, scene, node, material, asset, clip, track, keyframe, parameter and event mapping has a **stable identifier**. An identifier is 1–64 characters from `[A-Za-z0-9._-]`. New identifiers are lower-case UUIDs. Identifiers never change when something is renamed, reordered, saved or exported. A package's `packageID` is fixed per project (`exportSettings.packageID`), so hosts can recognise newer versions of the same animation.

## Project bundle

```
My Animation.animstudio/
  project.json          ProjectDocument (atomic write, verified by reading it back)
  project.backup.json   previous good version, used automatically if project.json is damaged
  Assets/               imported files: <id-prefix>-<sanitised-name>.<ext>
```

The main fields of `project.json` are `format`, `schemaVersion`, `requiredFeatures`, `id`, `name`, `createdAt`, `modifiedAt`, `generator`, `scenes[]`, `activeSceneID`, `materials[]`, `assets[]` and `exportSettings`.

Each asset has `relativePath` (always below `Assets/`), `sha256`, `byteSize`, `kind` and `includeInPackage`. Only these file types can be imported: png, jpg, jpeg, heic, tif, tiff, mp4, mov, m4v, wav, m4a, aac, mp3, usdz, obj, json and txt. Symbolic links and non-regular files are refused.

## Scene

| Field | Meaning |
| --- | --- |
| `nodes[]` | `id`, `name`, `parentID?`, `transform {position, rotation (degrees, X→Y→Z), scale}`, `visible`, `content`, `materialID?` |
| `content` | `{"type":"group"}`, `{"type":"mesh","primitive":"cube"\|"sphere"\|"plane"}`, `{"type":"camera","camera":{fieldOfView,near,far}}`, `{"type":"light","light":{type,color,intensity,range}}` |
| `clips[]` | `id`, `name`, `duration` (seconds), `tracks[]` |
| `tracks[]` | `id`, `nodeID`, `property` (`position`\|`rotation`\|`scale`), `keyframes[]` sorted by time with no two at the same time |
| `keyframes[]` | `id`, `time`, `value [x,y,z]`, `interpolation` (`linear`\|`step`\|`easeInOut`), which applies from this key to the next |
| `playback` | `frameRate`, `defaultClipID`, `loopMode` (`once`\|`loop`\|`pingPong`), `autoplay`, `speed` |
| `environment` | `backgroundColor`, `ambientColor`, `ambientIntensity` |
| `activeCameraID` | the camera players use (by default, the first camera) |
| `parameters[]` | exposed parameters, described below |
| `eventMappings[]` | named events, described below |

Before the first keyframe a track holds its first value, and after the last keyframe it holds its last value. A node property without a track keeps its base value.

### Exposed parameters (declarative)

```json
{ "id": "param-speed", "key": "speed", "displayName": "Speed",
  "binding": { "target": "playback.speed" }, "defaultValue": { "number": 1 }, "minimum": 0.1, "maximum": 4 }
```

| `binding.target` | Value |
| --- | --- |
| `playback.speed` | `number` (multiplies the package speed) |
| `node.visible` + `id` | `bool` |
| `material.baseColor` + `id` | `color` |
| `light.intensity` + `id` | `number` |

### Event mappings (declarative)

```json
{ "id": "event-tap", "event": "tap",
  "actions": [ { "action": "play", "clipID": "clip-intro", "loopMode": "once", "restart": true } ] }
```

The actions are `play` (`clipID`, `loopMode?`, `restart`), `pause`, `stop`, `seek` (`time`) and `setParameter` (`key`, `value`). Nothing in a project or package is executable, and no script language exists.

## Package

```
HCG Orbit-1.0.0.hcganim/
  manifest.json
  scene.json             PackageSceneFile: {format "hcg.animation.scene", schemaVersion, scene, materials, assets[]}
  assets/<asset-id>.<ext>   only assets marked for inclusion
```

`manifest.json`:

```json
{
  "format": "hcg.animation.package",
  "formatVersion": 1,
  "packageID": "hcg.sample.orbit",
  "packageVersion": "1.0.0",
  "name": "HCG Orbit",
  "createdAt": "2026-11-29T00:00:00Z",
  "generator": { "name": "Animation Studio", "version": "0.1.0" },
  "source": { "projectID": "…", "sceneID": "…" },
  "compatibility": { "minimumEngineVersion": 1, "renderer": "hcg.basic-lit.v1",
                     "requiredFeatures": ["scene.hierarchy.v1", "mesh.primitive.cube", "…"] },
  "entry": "scene.json",
  "files": [ { "path": "scene.json", "role": "scene", "size": 12630, "sha256": "…" } ],
  "playback": { "defaultClipID": "clip-idle", "autoplay": true, "loopMode": "loop", "speed": 1, "frameRate": 30 },
  "clips": [ { "id": "clip-intro", "name": "Intro", "duration": 2 } ],
  "parameters": [ { "key": "speed", "displayName": "Speed", "kind": "number", "defaultValue": { "number": 1 } } ],
  "events": ["tap", "idle", "success"]
}
```

The exported file is named `<sanitised project name>-<major.minor.patch>.hcganim`. An existing version is never overwritten silently. A version that is not newer than the last export produces a warning.

The export is assembled in a hidden staging folder. That folder is loaded back with `PackageLoader` (the same checks every player runs) before it is renamed into place.

### Validation on import (`PackageLoader`)

These checks run in this order. Any failure refuses the whole package with a specific error and a suggestion.

1. The package is a real directory, not a symbolic link.
2. `manifest.json` is a regular file of at most 1 MB.
3. `format` matches, `formatVersion` ≤ 1, and `minimumEngineVersion` ≤ the engine version. Every entry in `requiredFeatures` must be known; unknown ones are named in the error.
4. The manifest structure is valid:
   - At most 512 files.
   - Every path is relative and contains no `..`, `.`, empty components, `\`, `:`, control characters or leading `~`. Paths are at most 8 levels deep.
   - No duplicate paths (case-insensitive).
   - Hashes are valid hex.
   - Only allowed extensions; scripts and executables are refused even when listed.
   - Size limits: scene 32 MB, asset 512 MB, total 2 GB.
   - Exactly one scene file, and it is the entry.
5. The folder contains **only** the listed files (plus `.DS_Store`). Symbolic links and special files anywhere are refused.
6. Every listed file exists, is a regular file, and matches its size and its SHA-256.
7. `scene.json` has a matching format and version and decodes. Unknown node types, primitives, actions or parameter targets are named in the error.
8. The scene is consistent: unique identifiers, existing parents, no parent cycles, existing materials, tracks for existing nodes, valid lens and light values, events that play existing clips, and parameter types that match their bindings.
9. The manifest agrees with the scene (clips, events, parameters and assets), and the scene uses no feature the manifest fails to declare.

## Compatibility rules

- Readers refuse a newer `schemaVersion` or `formatVersion` with a message to update the app. They never guess.
- New capabilities get a new feature identifier (see `Feature` in `Compatibility.swift`). A file declares only the features it uses, so content without new features stays readable by older players.
- Within a version, fields are only ever added and they are optional. Readers ignore unknown JSON keys. Unknown **values**, such as a new node type, are refused with the name of the value.
