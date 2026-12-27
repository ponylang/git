use git = "../../git"

primitive _VersionFile
  fun apply(snapshot: git.Snapshot): ((git.ObjectId, String) | git.GitError) =>
    match \exhaustive\ snapshot.lookup_entry("VERSION")
    | let entry: git.Entry =>
      match \exhaustive\ snapshot.blob(entry)
      | let body: String => (entry.id, body)
      | let err: git.GitError => err
      end
    | let err: git.GitError => err
    end

class val _CheckVersion
  let _source: git.ObjectId
  let _version: String

  new val create(id: git.ObjectId, version: String) =>
    _source = id
    _version = version

  fun source(): git.ObjectId => _source

  fun diagnostic(): String => "Cannot read VERSION at the event commit. "

  fun prepare(snapshot: git.Snapshot): (_SetVersion | git.GitError) =>
    match \exhaustive\ _VersionFile(snapshot)
    | (let id: git.ObjectId, _) => _SetVersion(id, _version)
    | let err: git.GitError => err
    end

primitive _VersionCurrent

class val _SetVersion
  let _original: git.ObjectId
  let _version: String
  let _target: String

  new val create(original: git.ObjectId, version: String) =>
    _original = original
    _version = version
    _target = version + "\n"

  fun apply(snapshot: git.Snapshot, author: git.Signature)
    : (git.Update | git.GitError | _VersionCurrent)
  =>
    // The unchanged path bypasses the branch check in Snapshot.edit.
    if snapshot.tip != snapshot.commit then return git.InvalidRequest end
    match \exhaustive\ _VersionFile(snapshot)
    | (let id: git.ObjectId, let body: String) =>
      if body == _target then return _VersionCurrent end
      if id != _original then return git.Conflict end
      snapshot.edit(
        [git.Put("VERSION", _target)],
        author,
        "Update VERSION in preparation for " + _version + " release\n")
    | let err: git.GitError => err
    end
