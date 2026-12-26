use git = "../git"

primitive ArchiveExists
  """
  The proposed release archive already exists.
  """
  fun string(): String =>
    """
    Report that the archive already exists.
    """
    "The release notes archive already exists."

primitive RotateReleaseNotes
  """
  Archive a regular draft and empty it in one commit.
  """
  fun draft(snapshot: git.Snapshot): (git.ObjectId | git.GitError) =>
    """
    Get the draft ID from the snapshot used for the announcement.
    Check that the snapshot includes the bytes.
    """
    match \exhaustive\ snapshot.entries(".release-notes")
    | let entries: Array[git.Entry] val =>
      match \exhaustive\ _read(snapshot, entries)
      | (let id: git.ObjectId, _) => id
      | let err: git.GitError => err
      end
    | let err: git.GitError => err
    end

  fun apply(
    snapshot: git.Snapshot,
    version: String,
    author: git.Signature,
    expected: (git.ObjectId | None) = None)
    : (git.Update | git.GitError | ArchiveExists)
  =>
    """
    Supply a numeric release version such as 1.2.3. If expected is
    present, require the same draft ID as in the announcement.
    """
    if not ReleaseVersion(version) then return git.InvalidRequest end
    let archive: String = version + ".md"
    let entries =
      match \exhaustive\ snapshot.entries(".release-notes")
      | let list: Array[git.Entry] val => list
      | let err: git.GitError => return err
      end
    for entry in entries.values() do
      if entry.name == archive then return ArchiveExists end
    end
    match \exhaustive\ _read(snapshot, entries)
    | (let id: git.ObjectId, let data: String) =>
      match \exhaustive\ expected
      | let prior: git.ObjectId => if prior != id then return git.Conflict end
      | None => None
      end
      let changes: Array[git.Edit] =
        [ git.Put(".release-notes/" + archive, data)
          git.Put(".release-notes/next-release.md", "") ]
      let message: String = "Rotate release notes for " + version + "\n"
      snapshot.edit(changes, author, message)
    | let err: git.GitError => err
    end

  fun _read(snapshot: git.Snapshot, entries: Array[git.Entry] val)
    : ((git.ObjectId, String) | git.GitError)
  =>
    for entry in entries.values() do
      if entry.name == "next-release.md" then
        if entry.mode != "100644" then return git.InvalidRequest end
        return
          match \exhaustive\ snapshot.blob(entry)
          | let data: String => (entry.id, data)
          | let err: git.GitError => err
          end
      end
    end
    git.MissingPath
