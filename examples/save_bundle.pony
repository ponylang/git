use "files"
use git = "../git"

primitive SaveBundle
  """
  Save a bundle under a private working directory. A failed write can
  leave a partial file. Never reuse a directory from a previous run.
  """
  fun apply(env: Env, bundle: git.Bundle, report: Bool = false) =>
    """
    Create saved/repo.bundle. Set report to print the path after the
    file closes successfully. A write failure sets exit status 1.
    """
    if _Save(env, "repo.bundle", bundle.chunks) and report then
      env.out.print("saved/repo.bundle")
    end

primitive SaveSnapshot
  """
  Save a pack under a private working directory. A failed write can
  leave a partial file. Never reuse a directory from a previous run.
  """
  fun apply(env: Env, saved: git.PackedSnapshot) =>
    """
    Create saved/objects.pack and print the commit ID after a successful
    close. A write failure sets exit status 1.
    """
    if _Save(env, "objects.pack", [as ByteSeq: saved.pack]) then
      env.out.print(saved.snapshot.commit.hex)
    end

primitive _Save
  fun apply(env: Env, name: String, chunks: Array[ByteSeq] box): Bool =>
    let dir = FilePath(FileAuth(env.root), "saved")
    try
      if not dir.mkdir(true) then error end
      let file = CreateFile(dir.join(name)?) as File
      let ok = file.writev(chunks)
      file.dispose()
      if not ok or (file.errno() isnt FileOK) then error end
      true
    else
      env.err.print("Cannot create saved/" + name + ". Check the path.")
      env.exitcode(1)
      false
    end
