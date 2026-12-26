use git = "../../git"
use "files"

actor Main
  new create(env: Env) =>
    try
      let args = env.args
      let check = args(1)?.at("check-")
      let command = if check then args(1)?.trim(6) else args(1)? end
      let shallow = command.at("shallow-")
      let op = if shallow then command.trim(8) else command end
      let name = if op == "want-all" then "" else args(2)? end
      if (op == "local") or (op == "pinned") or (op == "limited") then
        let caps =
          recover val
            let rights: FileCaps = FileCaps
            rights.set(FileRead)
            rights.set(FileStat)
            if op != "limited" then rights.set(FileLookup) end
            rights
          end
        let root = FilePath(FileAuth(env.root), args(3)?, caps)
        match \exhaustive\ git.OpenRepository(root)
        | let err: git.GitError =>
          env.err.print(err.string())
          env.exitcode(1)
        | let repo: git.Repository =>
          let view =
            if op == "local" then repo.snapshot(name) else repo.at_id(name) end
          let s = view as git.Snapshot
          env.out.write(s.file(args(4)?) as String)
        end
        return
      end
      if op == "offline" then
        let pack = _read(env, "objects.pack")?
        let saved = git.ReadPack(pack, name) as git.Snapshot
        env.out.write(saved.file(args(3)?) as String)
        return
      end
      let who = git.Signature("CI Bot", "ci@example.org", 1700000000)?
      if op == "create" then
        let files = _files(env)?
        let root = git.CreateBranch(name, files, who, "Publish docs\n")
        _send(env, check, root as git.Update)?
        return
      end
      let remote = git.Discover.upload(_read(env, "upload.refs")?) as git.Remote
      if (op == "want-all") or (op == "all") or (op == "all-id") then
        let all = remote.fetch_all() as git.FetchAll
        if op == "want-all" then
          env.out.write(all.body)
          return
        end
        let repo = all.finish(_read(env, "response")?) as git.Repository
        let view =
          if op == "all" then repo.snapshot(name) else repo.at_id(name) end
        let selected = view as git.Snapshot
        env.out.write(selected.file(args(3)?) as String)
        return
      end
      if op == "delete" then
        _send(env, check, remote.delete_tag(name) as git.Update)?
        return
      end
      let fetch = remote.fetch(name, if shallow then 1 else 0 end) as git.Fetch
      if op == "want" then
        env.out.write(fetch.body)
        return
      end
      let result = fetch.finish(_read(env, "response")?)
      match result
      | let err: git.GitError =>
        env.err.print(err.string())
        env.exitcode(1)
        return
      end
      let snapshot = result as git.Snapshot
      match op
      | "export" | "limited-export" =>
        let caps =
          recover val
            let rights: FileCaps = FileCaps
            rights.set(FileMkdir)
            rights.set(FileStat)
            rights.set(FileLookup)
            rights.set(FileCreate)
            rights.set(FileRead)
            rights.set(FileWrite)
            if op == "export" then rights.set(FileChmod) end
            rights
          end
        let dest = FilePath(FileAuth(env.root), args(3)?, caps)
        match snapshot.export_to(dest)
        | let err: git.GitError =>
          env.err.print(err.string())
          env.exitcode(1)
        end
      | "read" => env.out.write(snapshot.file(args(3)?) as String)
      | "commit" => env.out.print(snapshot.commit.hex)
      | "tag" => _send(env, check, snapshot.tag_commit(args(3)?) as git.Update)?
      | "annotate" =>
        let annotation = snapshot.annotate(args(3)?, who, "Version 1\n")
        _send(env, check, annotation as git.Update)?
      | "replace" =>
        let files = _files(env)?
        let result' = snapshot.replace_all_files(files, who, "Publish docs\n")
        match \exhaustive\ result'
        | let proposal: git.Update => _send(env, check, proposal)?
        | let err: git.GitError =>
          env.err.print(err.string())
          if check or (err isnt git.NoChanges) then env.exitcode(1) end
        end
      | "edit" | "replay" =>
        let edits: Array[git.Edit] = [git.Put(args(3)?, _read(env, "value")?)]
        if (args.size() > 4) and (args(4)? != "") then
          edits.push(git.Remove(args(4)?))
        end
        let message = "Update release files\n"
        let update =
          if op == "edit" then
            snapshot.edit(edits, who, message)
          else
            let old = git.Discover.upload(_read(env, "old.refs")?) as git.Remote
            let request = old.fetch(name) as git.Fetch
            let response = _read(env, "old.response")?
            let base = request.finish(response) as git.Snapshot
            snapshot.replay(base, edits, who, message)
          end
        _send(env, check, update as git.Update)?
      else error
      end
    else
      env.err.print("Check the operation, ref, path and input files.")
      env.exitcode(1)
    end

  fun _files(env: Env): Array[git.Put] ? =>
    let files: Array[git.Put] = []
    var i: USize = 3
    while i < env.args.size() do
      files.push(git.Put(env.args(i)?, _read(env, env.args(i + 1)?)?))
      i = i + 2
    end
    files

  fun _send(env: Env, check: Bool, update: git.Update) ? =>
    let push = update.push(_read(env, "receive.refs")?) as git.Push
    if check then
      match push.finish(_read(env, "status")?)
      | let err: git.GitError =>
        env.err.print(err.string())
        env.exitcode(1)
      end
    else
      env.out.write(push.body)
    end

  fun _read(env: Env, name: String): String ? =>
    let file = OpenFile(FilePath(FileAuth(env.root), name)) as File
    let size = file.size()
    // read_string(0) can set FileEOF for an empty file.
    let data: String = if size == 0 then "" else file.read_string(size) end
    file.dispose()
    if (file.errno() isnt FileOK) or (data.size() != size) then error end
    data
