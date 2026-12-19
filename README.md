# StudyGrid

StudyGrid is an offline-first Flutter study companion. Course, subject, note,
material-reference, and calendar records are stored in a local SQLite database.
No account is needed to use the app. User preferences are saved locally.
Study notes can be reopened and continued with typed Markdown-style text,
ordered writing pages with normalized vector pen strokes, and images copied
into the app's local storage. Page changes, ordering, and deletion are saved as
part of the note. The notes list can be filtered by course and subject while
searching, and creating a note from a filtered view carries that course or
subject into the editor.
The notepad's Pan / zoom mode supports pinch zoom and one-finger panning;
Pen / draw mode locks those gestures so pointer input stays dedicated to
writing. Each page keeps its viewport transform for the current editing
session, while saved strokes remain normalized page coordinates and are
restored at fit-to-page scale. The page uses the theme's `surface` and
`outline` colors, with `surfaceContainerHighest` as its contrasting viewport
backdrop.

## Run

Install Flutter, then run:

```shell
flutter pub get
flutter create . --platforms android,ios
flutter run
```

This workspace includes the Android runner and the notification permissions and
receivers required for scheduled reminders.

Run the model tests with `flutter test`.

## Firebase account and backups

The Android app initializes Firebase from `lib/firebase_options.dart`. Enable
the **Email/Password** provider in Firebase Authentication and deploy
`firestore.rules` and `storage.rules` before using cloud backup:

```shell
firebase deploy --project studygrid-d9b81 --only firestore:rules,storage
```

In **Settings → Firebase Cloud Backup & Account**, students can create an
account or sign in, upload an explicit snapshot, and restore a selected
completed backup. StudyGrid continues to store and edit records locally; a
restore requires confirmation and replaces the local record set only after its
snapshot and attached files have downloaded successfully. Backups contain
courses, subjects, multi-page notes and strokes, materials, calendar events,
and file metadata. Materials and note images are stored in the account's
Firebase Storage folder, with their storage paths in the Firestore backup.
Large Firestore records are split into bounded Firestore chunks and reassembled
when restored, avoiding the per-document size limit.

## REST synchronization

Set a backend base URL in **Settings → Cloud synchronization**. The API should
provide JSON-array GET responses at `/courses`, `/subjects`, `/notes`,
`/materials`, and `/events`; POST creates at each collection; and PUT/DELETE
at `/{collection}/{id}`. Records sent to the API include an `id` and
`updatedAt`. Notes also include `createdAt`, `subjectId`, `courseId`, `content`,
`pages`, and `images`. Each page has an ordered `pageIndex` and its own
normalized 0–1 stroke points. The top-level `strokes` field mirrors the first
page for older clients. Note images are sent as JSON `dataBase64` content with
their file names; GET responses should return the same field so images can be
restored to local storage on another device. Local changes are committed first
and queued for retry when
offline. Sync applies queued changes before downloading remote records; newer remote
records replace older local copies unless that record has a pending local
change.

Attached lecture documents remain local file references. Their REST sync sends
metadata and the local path, not document bytes. Note images are limited to
20 MB each and remain available offline after they are copied into app storage.

Calendar assignment events include `title`, `date`, optional `time`,
`subjectId`, and a boolean `completed` flag. The Dashboard shows incomplete
deadlines in chronological order, including overdue assignments; marking one
submitted updates the same offline-first event record shown in the Calendar.
Assignment times accept 24-hour (`23:59`) or 12-hour (`11:59 PM`) formats.
