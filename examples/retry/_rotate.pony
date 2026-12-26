use ".."
use git = "../../git"

class val _CheckDraft
  let _source: git.ObjectId
  let _version: String

  new val create(id: git.ObjectId, version: String) =>
    _source = id
    _version = version

  fun source(): git.ObjectId => _source

  fun diagnostic(): String => "Cannot read the announced draft. "

  fun prepare(snapshot: git.Snapshot): (_Rotate | git.GitError) =>
    match \exhaustive\ RotateReleaseNotes.draft(snapshot)
    | let id: git.ObjectId => _Rotate(_version, id)
    | let err: git.GitError => err
    end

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
