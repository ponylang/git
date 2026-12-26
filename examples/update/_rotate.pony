use ".."
use git = "../../git"

primitive _ArchiveExists

primitive _Rotate
  fun apply(snapshot: git.Snapshot, version: String, author: git.Signature)
    : (git.Update | git.GitError | _ArchiveExists)
  =>
    if not version.at("version=") then return git.InvalidRequest end
    let stem = version.trim(8)
    if not ReleaseVersion(stem) then return git.InvalidRequest end
    let archive: String = stem + ".md"
    let source = "next-release.md"
    var contents: (String | None) = None
    match \exhaustive\ snapshot.entries(".release-notes")
    | let entries: Array[git.Entry] val =>
      for entry in entries.values() do
        if entry.name == archive then return _ArchiveExists end
        if entry.name == source then
          if entry.mode != "100644" then return git.InvalidRequest end
          match \exhaustive\ snapshot.blob(entry)
          | let data: String => contents = data
          | let err: git.GitError => return err
          end
        end
      end
    | let err: git.GitError => return err
    end
    match \exhaustive\ contents
    | None => git.MissingPath
    | let data: String =>
      let changes: Array[git.Edit] =
        [ git.Put(".release-notes/" + archive, data)
          git.Put(".release-notes/" + source, "") ]
      snapshot.edit(changes, author, "Rotate release notes for " + stem + "\n")
    end
