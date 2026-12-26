use ".."
use "collections"
use git = "../../git"

primitive _ReadNotes
  fun apply(args: Array[String] val, start: USize, stop: USize)
    : (Array[String] val | String) ?
  =>
    if (stop <= start) or (stop > (start + 100)) then
      return "Supply 1 to 100 notes with note=NAME.md."
    end
    let names = recover iso Array[String] end
    let seen = Set[String]
    for i in Range[USize].till(start, stop) do
      let arg = args(i)?
      if not arg.at("note=") then return "Use note=NAME.md for each note." end
      let name = arg.trim(5)
      if name.size() > (4096 - ".release-notes/".size()) then
        return "A note path exceeds 4096 bytes."
      end
      if (name.size() <= 3) or name.contains("/") or name.contains("\\") or
        name.contains("\x00") or (name.trim(name.size() - 3) != ".md")
      then
        return "Use a .md filename directly under .release-notes."
      end
      if (name == "next-release.md") or
        ReleaseVersion(name.trim(0, name.size() - 3))
      then
        return "Exclude next-release.md and version files."
      end
      if seen.contains(name) then return "Supply each note only once." end
      seen.set(name)
      names.push(name)
    end
    consume names

primitive _NoteFiles
  fun apply(snapshot: git.Snapshot): (Map[String, git.Entry] | git.GitError) =>
    match \exhaustive\ snapshot.entries(".release-notes")
    | let entries: Array[git.Entry] val =>
      let files = Map[String, git.Entry](entries.size())
      for entry in entries.values() do files(entry.name) = entry end
      files
    | let err: git.GitError => err
    end

class val _Notes
  let _names: Array[String] val

  new val create(names: Array[String] val) => _names = names

  fun apply(snapshot: git.Snapshot, author: git.Signature)
    : (git.Update | git.GitError)
  =>
    let files =
      match \exhaustive\ _NoteFiles(snapshot)
      | let found: Map[String, git.Entry] => found
      | let err: git.GitError => return err
      end
    let destination = "next-release.md"
    let limit: USize = 67_108_864
    var left = limit
    let out = recover iso String end
    let edits = Array[git.Edit]
    try
      if files.contains(destination) then
        match \exhaustive\ snapshot.blob(files(destination)?)
        | let bytes: String =>
          left = left -? bytes.size()
          out.append(bytes)
        | let err: git.GitError => return err
        end
      end
      for name in _names.values() do
        if not files.contains(name) then return git.MissingPath end
        match \exhaustive\ snapshot.blob(files(name)?)
        | let bytes: String =>
          // Different names can refer to the same large blob.
          left = left -? bytes.size()
          let end_pos = _trim(bytes)?
          if (end_pos + 2) > (limit - out.size()) then
            return git.InvalidRequest
          end
          out .> append(bytes, 0, end_pos) .> append("\n\n")
          edits.push(git.Remove(".release-notes/" + name))
        | let err: git.GitError => return err
        end
      end
    else
      return git.InvalidRequest
    end
    edits.push(git.Put(".release-notes/" + destination, consume out))
    snapshot.edit(edits, author, "Collect release notes\n")

  fun _trim(bytes: String): USize ? =>
    var n = bytes.size()
    while n > 0 do
      match bytes(n - 1)?
      | ' ' | '\t' | '\r' | '\n' | '\f' | '\v' => n = n - 1
      else break
      end
    end
    n
