use ".."
use git = "../../git"

class val _Rotate
  let _version: String
  let _draft: git.ObjectId

  new val create(version: String, draft: git.ObjectId) =>
    _version = version
    _draft = draft

  fun apply(snapshot: git.Snapshot, author: git.Signature)
    : (git.Update | git.GitError | ArchiveExists)
  =>
    RotateReleaseNotes(snapshot, _version, author, _draft)
