use "../../examples"
use fetch = "../../examples/fetch"
use "files"
use "net"
use git = "../../git"
use https = "../../git/https"

actor Main
  new create(env: Env) =>
    try
      let args = env.args
      let mode = args(1)?
      if mode == "offline" then
        let saved = git.ReadBundle(ReadInput.bundle(env)?) as git.Repository
        let view = saved.at_id(args(2)?) as git.Snapshot
        env.out.write(view.file(args(3)?) as String)
        return
      end
      let credentials =
        if (mode == "auth") or (mode == "listing") then
          https.Basic("test", "a:b")?
        end
      let roots =
        if args.size() > 4 then
          let caps =
            recover val
              let rights: FileCaps = FileCaps
              if mode != "no-read" then rights.set(FileRead) end
              if mode != "no-stat" then rights.set(FileStat) end
              rights
            end
          let path: String =
            if mode == "nul" then args(4)? + "\x00extra" else args(4)? end
          FilePath(FileAuth(env.root), path, caps)
        end
      let server =
        https.Server(
          TCPConnectAuth(env.root),
          "localhost",
          "/a/r.git",
          args(2)?.u16()?,
          credentials,
          args(3)?.u64()?,
          roots)?
      if (mode == "pack-full") or (mode == "pack-commit-full") then
        let done =
          {(result: (git.PackedSnapshot | https.Failure))
            (client: Main tag = this)
          =>
            client._save_pack(env, result)
          } val
        if mode == "pack-full" then
          server.fetch_pack(args(5)?, done, 0)
        else
          server.fetch_commit_pack(args(5)?, done, 0)
        end
        return
      end
      if mode == "listing" then
        _Listing(env, server, args(5)?)
        return
      end
      if mode == "--select" then
        fetch.SavePack.select(env, server, 5)
        return
      end
      if mode == "--refresh-pack" then
        fetch.SavePack.refresh(env, server, 5)
        return
      end
      if mode == "--pack" then
        fetch.SavePack(env, server, 5)
        return
      end
      if mode == "--includes" then
        fetch.CheckHistory(env, server, 5)
        return
      end
      if mode == "--added" then
        fetch.AddedPaths(env, server, 5)
        return
      end
      if (mode == "batch") or (mode == "batch-full") then
        let ids: Array[String] val = recover val args.slice(5) end
        let done =
          {(result: (Array[git.Snapshot] val | https.Failure)) =>
            match \exhaustive\ result
            | let views: Array[git.Snapshot] val =>
              for view in views.values() do env.out.print(view.commit.hex) end
            | let err: https.Failure => env.out.print(err.string())
            end
          } val
        if mode == "batch" then
          server.fetch_commits(ids, done)
        else
          server.fetch_commits(ids, done, 0)
        end
        return
      end
      if (mode == "added") or (mode == "added-one") then
        server.fetch_commit(
          args(5)?,
          {(result: (git.Snapshot | https.Failure)) =>
            match \exhaustive\ result
            | let view: git.Snapshot =>
              match \exhaustive\ view.additions(".release-notes")
              | let added: Array[git.Addition] val =>
                for item in added.values() do env.out.print(item.path) end
              | let err: git.GitError => env.out.print(err.string())
              end
            | let err: https.Failure =>
              env.err.print(err.string())
              env.exitcode(8)
            end
          } val,
          if mode == "added" then 2 else 1 end)
        return
      end
      if (mode == "pin") or (mode == "pin-full") then
        let done =
          {(result: (git.Snapshot | https.Failure)) =>
            match \exhaustive\ result
            | let view: git.Snapshot =>
              try
                let data = view.file("VERSION") as String
                if (view.name != "") or (view.tip != view.commit) then
                  error
                end
                env.out.print(view.commit.hex + " " + data)
              else
                env.exitcode(7)
              end
            | let err: https.Failure => env.out.print(err.string())
            end
          } val
        if mode == "pin" then
          server.fetch_commit(args(5)?, done)
        else
          server.fetch_commit(args(5)?, done, 0)
        end
        return
      end
      if mode == "private" then
        fetch.RefreshBundle(env, server where private_cache = true)
        return
      end
      if mode == "refresh" then
        fetch.RefreshBundle(env, server)
        return
      end
      if mode == "bundle" then
        server.fetch_bundle(
          {(result: (git.Bundle | https.Failure))(client: Main tag = this) =>
            client._save(env, result)
          } val)
        return
      end
      if mode == "atomic" then
        server.fetch_all(
          {(result: (git.Repository | https.Failure)) =>
            match \exhaustive\ result
            | let repo: git.Repository =>
              try
                let old = repo.snapshot("refs/tags/trigger") as git.Snapshot
                let target = repo.snapshot("refs/heads/main") as git.Snapshot
                let who = git.Signature("CI", "ci@example.org", 1700000000)?
                let pair =
                  target.annotate_and_delete_tag(
                    "refs/tags/v1",
                    who,
                    "Version 1\n",
                    old.tag_ref() as git.TagRef) as git.AtomicTags
                server.push(pair, _Report(env))
              else
                env.exitcode(9)
              end
            | let err: https.Failure => env.out.print(err.string())
            end
          } val)
        return
      end
      if mode == "all" then
        server.fetch_all(
          {(result: (git.Repository | https.Failure)) =>
            match \exhaustive\ result
            | let repo: git.Repository =>
              try
                let first = repo.snapshot("refs/tags/base") as git.Snapshot
                let last = repo.snapshot("refs/heads/main") as git.Snapshot
                let a = first.file("VERSION") as String
                let b = last.file("VERSION") as String
                env.out.print(a + " to " + b)
              else
                env.exitcode(5)
              end
            | let err: https.Failure => env.out.print(err.string())
            end
          } val)
        return
      end
      let name = if mode == "missing" then "HEADLESS" else "refs/heads/main" end
      let done =
        {(result: (git.Snapshot | https.Failure))(client: Main tag = this) =>
          client._received(env, server, result, mode)
        } val
      if mode == "shallow" then
        server.fetch(name, done, 1)
      else
        server.fetch(name, done)
      end
    else
      env.exitcode(2)
    end

  be _save_pack(env: Env, result: (git.PackedSnapshot | https.Failure)) =>
    match \exhaustive\ result
    | let saved: git.PackedSnapshot => SaveSnapshot(env, saved)
    | let err: https.Failure =>
      env.err.print(err.string())
      env.exitcode(1)
    end

  be _save(env: Env, result: (git.Bundle | https.Failure)) =>
    match \exhaustive\ result
    | let err: https.Failure => env.out.print(err.string())
    | let bundle: git.Bundle =>
      try
        let path = FilePath(FileAuth(env.root), "saved.bundle")
        let file = CreateFile(path) as File
        let ok = file.writev(bundle.chunks)
        file.dispose()
        if not ok or (file.errno() isnt FileOK) then error end
        let head = bundle.repository.snapshot("HEAD") as git.Snapshot
        env.out.print(head.file("VERSION") as String)
      else
        env.exitcode(6)
      end
    end

  be _received(
    env: Env,
    server: https.Server,
    result: (git.Snapshot | https.Failure),
    mode: String)
  =>
    match \exhaustive\ result
    | let err: https.Failure => env.out.print(err.string())
    | let snapshot: git.Snapshot =>
      try
        let data = snapshot.file("VERSION") as String
        if (mode == "push") or (mode == "auth") then
          let who = git.Signature("CI", "ci@example.org", 1700000000)?
          let edits: Array[git.Edit] = [git.Put("VERSION", data + "!")]
          let update = snapshot.edit(edits, who, "Update\n") as git.Update
          server.push(update, _Report(env))
        else
          server.discover(
            {(remote: (git.Remote | https.Failure)) =>
              try
                let parent = (remote as git.Remote).refs("refs/tags/base")?
                match \exhaustive\ snapshot.includes(parent)
                | true => env.out.print("full " + data)
                | false => env.out.print("unrelated")
                | let err: git.GitError => env.out.print(err.string())
                end
              else
                env.exitcode(4)
              end
            } val)
        end
      else
        env.exitcode(3)
      end
    end

primitive _Report
  fun apply(env: Env): {((None | https.Failure))} val =>
    {(status: (None | https.Failure)) =>
      match \exhaustive\ status
      | None => env.out.print("ok")
      | let err: https.Failure => env.out.print(err.string())
      end
    } val
