use "collections"
use git = "../../git"

// Keep the argument name so a retry can release the event tree buffer.
type _ExpectedNote is (String, git.ObjectId, Bool)

class val _CheckNotes
  let _source: git.ObjectId
  let _names: Array[String] val

  new val create(id: git.ObjectId, names: Array[String] val) =>
    _source = id
    _names = names

  fun source(): git.ObjectId => _source

  fun diagnostic(): String => "Cannot read the notes at the event commit. "

  fun prepare(snapshot: git.Snapshot): (_RemoveNotes | git.GitError) =>
    let files =
      match \exhaustive\ _NoteFiles(snapshot)
      | let found: Map[String, git.Entry] => found
      | let err: git.GitError => return err
      end
    let expected = recover iso Array[_ExpectedNote] end
    for name in _names.values() do
      match \exhaustive\ _Fragment(snapshot, files, name)
      | let entry: git.Entry =>
        expected.push((name, entry.id, entry.mode == "100755"))
      | let err: git.GitError => return err
      end
    end
    _RemoveNotes(consume expected)

primitive _Fragment
  fun apply(snapshot: git.Snapshot, files: Map[String, git.Entry], name: String)
    : (git.Entry | git.GitError)
  =>
    let entry = try files(name)? else return git.MissingPath end
    // A tree entry alone does not establish that the blob is readable.
    match \exhaustive\ snapshot.blob(entry)
    | let bytes: String => entry
    | let err: git.GitError => err
    end

class val _RemoveNotes
  let _expected: Array[_ExpectedNote] val

  new val create(expected: Array[_ExpectedNote] val) => _expected = expected

  fun apply(snapshot: git.Snapshot, author: git.Signature)
    : (git.Update | git.GitError)
  =>
    let files =
      match \exhaustive\ _NoteFiles(snapshot)
      | let found: Map[String, git.Entry] => found
      | let err: git.GitError => return err
      end
    let edits = Array[git.Edit]
    for (name, id, executable) in _expected.values() do
      match \exhaustive\ _Fragment(snapshot, files, name)
      | let entry: git.Entry =>
        if (entry.id != id) or ((entry.mode == "100755") != executable) then
          return git.Conflict
        end
        edits.push(git.Remove(".release-notes/" + name))
      | let err: git.GitError => return err
      end
    end
    snapshot.edit(edits, author, "Remove release notes\n")
