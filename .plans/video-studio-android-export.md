## Goal and scope

Restore Android Video Studio GIF, original video, MP4 and WebM Save As. Preserve Windows behavior; migrate shared single-file export callers. WebM batch export is separate.

## Findings

- `lib/core/services/files/export_service.dart:8` omits bytes from `saveFile`; locked `file_picker` 8.3.7 (`pubspec.lock:323`) throws `ArgumentError` on Android before opening the picker. Calls also assume the result is a local file path.
- Studio direct and encoded paths converge on this service (`lib/features/video_studio/controller/video_studio_controller.dart:1503`, `:1609`); other GIF tools and single WebM exports share it. Save exceptions currently escape UI handling.
- Existing Android SAF channel and stream helper live in `MainActivity.kt:104` and `PngDocuments.kt:33`; current MIME and source checks target images. Recents assume paths and local thumbnails (`lib/features/home/widgets/recents_strip.dart:105`).
- Android documents say `ACTION_CREATE_DOCUMENT` creates a new document and resolves name collisions; provider operations and URI grants vary ([SAF guide](https://developer.android.com/training/data-storage/shared/documents-files)). Output stream `w` behavior is provider-dependent ([ContentResolver](https://developer.android.com/reference/android/content/ContentResolver)). Activity and process can die while picker is open; additional state requires restoration ([activity results](https://developer.android.com/training/basics/intents/result)).

## Steps

1. Add generic Android SAF single-file save in `MainActivity.kt` and native document utilities. Use `ACTION_CREATE_DOCUMENT`, `CATEGORY_OPENABLE`, correct MIME and suggested extension; stream the existing local output off the UI thread with bounded buffer. Serialize picker requests. Validate URI, provider display name/extension and output stream; treat null, write and close failures as errors. Do not claim success before close. Never assume a returned URI is a local path. Verify cancellation, provider errors, collisions and large files.
2. Treat picker and copy as a lifecycle-managed operation: preserve request metadata across activity recreation, or explicitly fail interrupted operations and offer retry; never silently resume with a stale/missing source or unresolved method result. Process death must not report success; retain recoverable job output until completion or later stale cleanup. Guard double taps and prevent cleanup while copying. Exercise rotation, backgrounding and process death on device.
3. In `export_service.dart`, return a typed destination (local path or document URI plus actual display name); keep cancel distinct from failure. Migrate every single-file caller, including GIF tools and WebM converter; preserve Windows behavior and batch contract. Show localized save errors and allow retry without losing source/edits in Studio (`action_bar.dart`, controller). Clean only job-owned files once no longer needed. Verify direct and encoded paths, cancel, failure, repeat and concurrent requests.
4. Update recents serialization and UI for URI plus display name, retaining old path entries. Do not use `File(uri)`; use a fallback thumbnail for URI entries. Since cards only open the tool, avoid persistent URI grants unless later functionality needs them. Test migration and rendering.
5. Run focused service, controller and recents tests and `flutter analyze`. On Android test GIF, original video, edited MP4 and WebM, large input, cancellation, provider failure, retry, duplicate name, local and cloud providers, and lifecycle interruptions; compare saved bytes where readable. Check Windows Save As regression.

## Risks and open questions

- A provider may leave a partial document after failure or defer cloud upload. Avoid deleting a document unless ownership is certain; report failure and possible partial output. Stream close alone cannot guarantee cloud durability. Android device and provider testing remains necessary.
- Process death can destroy editor state; recovery must either restore enough state safely or clearly report interruption on return. WebM batch folder export needs separate investigation.
