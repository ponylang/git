use "collections"
use ".."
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
      if op == "pick-commit" then
        if (args(1)? != op) or (args.size() != 5) then error end
        _pick_commit(env, args(2)?, args(3)?, _indexed_dir(env, args(4)?))
        return
      end
      if op == "objects-pin" then
        if (args(1)? != op) or (args.size() < 4) or (args.size() > 1003) then
          error
        end
        _objects(env, _indexed_dir(env, args(2)?))
        return
      end
      if op == "select-pack" then
        if (args(1)? != op) or (args.size() < 3) or (args.size() > 100_002) then
          error
        end
        _select_pack(env)
        return
      end
      if (op == "commit-tree") or (op == "commit-tree-offsets") or
        (op == "commit-tree-author")
      then
        if (args(1)? != op) or (args.size() < 3) or (args.size() > 100_003) then
          error
        end
        _commit_tree(env, op)
        return
      end
      if op == "index-pack" then
        if (args(1)? != op) or (args.size() != 2) then error end
        _index_pack(env)
        return
      end
      if (op == "hash-object") or (op == "encode-loose") then
        _from_body(env, op)?
        return
      end
      if op == "loose-file" then
        if (args(1)? != op) or (args.size() < 4) or (args.size() > 1027) then
          error
        end
        let arg = args(3)?
        if not arg.at("path=") or (arg.size() == 5) then
          _invalid_path(env)
          return
        end
        _loose_file(env, args(2)?, arg.trim(5))
        return
      end
      if op == "decode-loose" then
        _decode_loose(env)
        return
      end
      if (op == "merge-leaves") or (op == "merge-modes") then
        if (args(1)? != op) or (args.size() != 2) then error end
        _merge_leaves(env, op == "merge-modes")
        return
      end
      if (op == "apply-hunks") or (op == "reverse-hunks") then
        if (args(1)? != op) or (args.size() != 2) then
          env.err.print("Use " + op + " with no arguments.")
          env.exitcode(1)
          return
        end
        _apply_hunks(env, op == "reverse-hunks")
        return
      end
      if op == "merge-lines" then
        if (args(1)? != op) or (args.size() != 2) then
          env.err.print("Use merge-lines with no arguments.")
          env.exitcode(1)
          return
        end
        _merge_lines(env)
        return
      end
      if (op == "diff-lines") or (op == "diff-hunks") or
        (op == "diff-numstat") or
        (op == "diff-stat") or (op == "diff-check") or (op == "similarity")
      then
        _compare_files(env, op)
        return
      end
      if op == "make-tag" then
        if (args(1)? != op) or (args.size() != 5) then error end
        _make_tag(env)
        return
      end
      if (op == "make-trees") or (op == "make-index") or
        (op == "make-index-v4")
      then
        if (args(1)? != op) or (args.size() != 2) then error end
        _from_paths(env, op)
        return
      end
      if op == "make-tree" then
        if (args(1)? != op) or (args.size() != 2) then error end
        _make_tree(env)
        return
      end
      let prefix_option = "prefix="
      if op == "pack-nearest-tags" then
        if args(1)? != op then error end
        let filtered_tags = args(3)?.at(prefix_option)
        let first: USize = if filtered_tags then 4 else 3 end
        if (args.size() <= first) or ((args.size() - first) > 100_001) then
          error
        end
        let prefix =
          if filtered_tags then args(3)?.trim(prefix_option.size()) else "" end
        _pack_tags(env, args(2)?, first, prefix)
        return
      end
      if (op == "pack-log") or (op == "pack-path-history") then
        let count: USize = if op == "pack-log" then 4 else 5 end
        if (args.size() != count) or (args(1)? != op) then error end
        let id =
          try git.ObjectId.from_hex(args(2)?)?
          else
            _invalid_id(env, "The commit ID")
            return
          end
        let limit =
          match _page_limit(args(3)?)
          | let n: USize => n
          else
            _invalid_limit(env)
            return
          end
        match \exhaustive\ _pack_repository(env)
        | let repo: git.Repository =>
          if op == "pack-log" then
            _print_log(env, repo.first_parent_log(id, limit))
          else
            _print_path_history(env, repo.path_history(id, args(4)?, limit))
          end
        | let err: git.GitError => _fail(env, err)
        | None => None
        end
        return
      end
      if op == "read-index" then
        if (args.size() != 2) or (args(1)? != op) then error end
        let data =
          try ReadInput(env, "saved.index", 16_777_216)?
          else
            env.err.print("Cannot read saved.index. The limit is 16 MiB.")
            env.exitcode(1)
            return
          end
        _print_index(env, git.ReadIndex(data))
        return
      end
      if op == "pack-ids" then
        if (args.size() != 2) or (args(1)? != op) then error end
        match \exhaustive\ _pack_repository(env)
        | let repo: git.Repository => _print_ids(env, repo.object_ids())
        | let err: git.GitError => _fail(env, err)
        | None => None
        end
        return
      end
      let name =
        match op
        | "want-all" | "bundle" | "want-refresh" | "remote-head" => ""
        else args(2)?
        end
      if op == "pack-reachable" then
        if (args(1)? != op) or (args.size() != 3) then error end
        let start =
          try git.ObjectId.from_hex(name)?
          else
            _invalid_id(env, "The object ID")
            return
          end
        match \exhaustive\ _pack_repository(env)
        | let repo: git.Repository =>
          _history_ids(env, repo.reachable_commits(start))
        | let err: git.GitError => _fail(env, err)
        | None => None
        end
        return
      end
      match op
      | "tree-leaves" | "tree-entries" | "tree-entry" | "tree-file"
      | "pack-tree-leaves" | "pack-tree-entries" | "pack-tree-entry"
      | "pack-tree-file" =>
        _read_tree(env, op, name)?
        return
      end
      if op == "diff-staged" then
        if (args(1)? != op) or (args.size() != 4) then error end
        let dir = _indexed_dir(env, args(3)? where seek = name != "empty")
        try
          let base = if name != "empty" then git.ObjectId.from_hex(name)? end
          _diff(env, git.OpenRepository.diff_staged(dir, base))
        else
          _invalid_id(env, "The base ID")
        end
        return
      end
      if (op == "staged-tree-id") or (op == "staged-tree-pack") then
        if (args(1)? != op) or (args.size() != 3) then error end
        let source = _indexed_dir(env, name where seek = false)
        if op == "staged-tree-pack" then
          match \exhaustive\ git.OpenRepository.staged_tree(source)
          | let staged: git.StagedTree => _write_pack(env, staged.objects)
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
        match \exhaustive\ git.OpenRepository.staged_tree_id(source)
        | let tree: git.ObjectId => env.out.print(tree.hex)
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      if (op == "short-id") or (op == "pack-short-id") then
        let packed_id = op == "pack-short-id"
        let count: USize = if packed_id then 4 else 5 end
        if (args(1)? != op) or (args.size() != count) then error end
        let id =
          try git.ObjectId.from_hex(name)?
          else
            _invalid_id(env, "The object ID")
            return
          end
        let minimum =
          match \exhaustive\ _decimal(args(3)?, 2)
          | let n: USize if (n >= 4) and (n <= 40) => n
          else
            env.err.print("Supply a minimum of 4 to 40 digits.")
            env.exitcode(1)
            return
          end
        let result =
          if packed_id then
            match \exhaustive\ _pack_repository(env)
            | let repo: git.Repository => repo.short_id(id, minimum)
            | let err: git.GitError => err
            | None => return
            end
          else
            let dir = _indexed_dir(env, args(4)?)
            git.OpenRepository.short_id(dir, id, minimum)
          end
        match \exhaustive\ result
        | let text: String => env.out.print(text)
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      if op == "matching-ids" then
        if (args(1)? != op) or (args.size() != 4) then error end
        let dir = _indexed_dir(env, args(3)?)
        match \exhaustive\ git.OpenRepository.matching_ids(dir, name)
        | let ids: Array[git.ObjectId] val => _print_ids(env, ids)
        | git.InvalidRequest =>
          env.err.print("Supply 4 to 40 lowercase hexadecimal digits.")
          env.exitcode(1)
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      if op == "local-head" then
        if (args(1)? != op) or (args.size() != 3) then error end
        let source = _indexed_dir(env, name where seek = false)
        match \exhaustive\ git.OpenRepository.head(source)
        | let ref_name: String => env.out.print(ref_name)
        | let detached: git.ObjectId => env.out.print(detached.hex)
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      if op == "index" then
        if (args(1)? != op) or (args.size() != 3) then error end
        let source = _indexed_dir(env, name where seek = false)
        _print_index(env, git.OpenRepository.index(source))
        return
      end
      if (op == "pack-object") or (op == "bundle-object") then
        _saved_object(env, op, name)?
        return
      end
      if op.at("bundle-") then
        _open_bundle(env, op, name)?
        return
      end
      if (op == "diff-trees") or (op == "pack-diff-trees") then
        let count: USize = if op == "diff-trees" then 5 else 4 end
        if (args(1)? != op) or (args.size() != count) then error end
        try
          let base = _tree_id(name)?
          let tip = _tree_id(args(3)?)?
          if op == "diff-trees" then
            let dir = _indexed_dir(env, args(4)?)
            _diff(env, git.OpenRepository.diff_trees(dir, base, tip))
          else
            match \exhaustive\ _pack_repository(env)
            | let repo: git.Repository => _diff(env, repo.diff_trees(base, tip))
            | let err: git.GitError => _fail(env, err)
            | None => None
            end
          end
        else
          _invalid_id(env, "Each tree ID other than 'empty'")
        end
        return
      end
      let packed =
        (op == "pack-ahead-behind") or (op == "pack-range") or
          (op == "pack-diff")
      let renames =
        (op == "exact-renames") or (op == "match-renames") or
          (op == "detect-renames")
      if packed or (op == "diff-pins") or renames or
        (op == "merge-bases") or (op == "ahead-behind") or
        (op == "commit-range")
      then
        let count: USize = if packed then 4 else 5 end
        if (args(1)? != op) or (args.size() != count) then error end
        try
          let base = git.ObjectId.from_hex(name)?
          let tip = git.ObjectId.from_hex(args(3)?)?
          if packed then
            match \exhaustive\ _pack_repository(env)
            | let repo: git.Repository =>
              if op == "pack-diff" then
                _diff(env, repo.diff(base, tip))
              elseif op == "pack-range" then
                _history_ids(env, repo.commit_range(base, tip))
              else
                _counts(env, repo.compare_history(base, tip))
              end
            | let err: git.GitError => _fail(env, err)
            | None => None
            end
            return
          end
          let dir = _indexed_dir(env, args(4)?)
          if renames then
            _renames(env, git.OpenRepository.diff(dir, base, tip), dir, op)
          elseif op == "diff-pins" then
            _diff(env, git.OpenRepository.diff(dir, base, tip))
          elseif op == "ahead-behind" then
            _counts(env, git.OpenRepository.compare_history(dir, base, tip))
          else
            let result =
              if op == "commit-range" then
                git.OpenRepository.commit_range(dir, base, tip)
              else
                git.OpenRepository.merge_bases(dir, base, tip)
              end
            _history_ids(env, result)
          end
        else
          _invalid_id(env, "Each " + op + " ID")
        end
        return
      end
      let exporting =
        (op == "indexed-export-dir") or (op == "indexed-export-dir-pin")
      let dates = (op == "local-times") or (op == "local-times-pin")
      let reading_tag = (op == "local-tag") or (op == "local-tag-pin")
      let building = (op == "build-index") or (op == "build-index-pin")
      let reading_object = (op == "object-pin") or (op == "parse-pin")
      let listing = (op == "leaves") or (op == "leaves-pin")
      let reachable = (op == "reachable") or (op == "reachable-pin")
      let nearest = (op == "nearest-tags") or (op == "nearest-tags-pin")
      let inspecting =
        nearest or reachable or (op == "local-message-pin") or
        listing or building or dates or reading_tag or reading_object or
        (op == "peel-pin") or (op == "local-info") or (op == "local-info-pin")
      let history = (op == "first-parent") or (op == "first-parent-pin")
      let filtered =
        (op == "path-history") or (op == "path-history-pin") or
          (op == "origins-pin")
      if inspecting or exporting or history or filtered or
        (op == "ancestor") or (op == "ancestor-pin") or
        (op == "indexed") or (op == "indexed-pin") or
        (op == "file") or (op == "file-pin") or
        (op == "entry") or (op == "entry-pin") or
        (op == "entries") or (op == "entries-pin") or
        (op == "includes") or (op == "includes-pin") or
        (op == "added") or (op == "added-pin")
      then
        let count: USize =
          if nearest and (args.size() == 5) and args(4)?.at(prefix_option)
          then
            5
          elseif inspecting then 4
          elseif exporting or filtered then 6
          else 5
          end
        if (args(1)? != op) or (args.size() != count) then error end
        let dir = _indexed_dir(env, args(3)?)
        let tip: (String | git.ObjectId) =
          match op
          | "local-tag-pin" | "local-times-pin" | "local-info-pin" | "file-pin"
          | "added-pin" | "includes-pin" | "first-parent-pin" | "ancestor-pin"
          | "build-index-pin" | "path-history-pin" | "leaves-pin"
          | "entries-pin" | "object-pin" | "parse-pin" | "peel-pin"
          | "nearest-tags-pin" | "origins-pin" | "local-message-pin"
          | "entry-pin" | "indexed-export-dir-pin" | "reachable-pin" =>
            try git.ObjectId.from_hex(name)?
            else
              _invalid_id(env, op)
              return
            end
          else name
          end
        if nearest then
          let prefix =
            if count == 5 then args(4)?.trim(prefix_option.size()) else "" end
          _tags(
            env,
            git.OpenRepository.nearest_first_parent_tags(dir, tip, prefix))
          return
        end
        if reachable then
          _history_ids(env, git.OpenRepository.reachable_commits(dir, tip))
          return
        end
        if listing then
          _leaves(env, git.OpenRepository.leaves(dir, tip))
          return
        end
        if building then
          match \exhaustive\ git.OpenRepository.index_bytes(dir, tip)
          | let data: String => env.out.write(data)
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
        if op == "peel-pin" then
          let peeled = git.OpenRepository.peel_object(dir, tip as git.ObjectId)
          match \exhaustive\ peeled
          | let item: git.GitObject => env.out.print(item.id.hex)
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
        if reading_object then
          let obj = git.OpenRepository.read_object(dir, tip as git.ObjectId)
          if op == "parse-pin" then _parse_object(env, obj)
          else _object_body(env, obj)
          end
          return
        end
        if (op == "ancestor") or (op == "ancestor-pin") then
          let arg = args(4)?
          if not arg.at("suffix=") then error end
          let result =
            git.OpenRepository.resolve_ancestor(dir, tip, arg.trim(7))
          match \exhaustive\ result
          | let id: git.ObjectId => env.out.print(id.hex)
          | None => env.out.print("")
          | git.InvalidRequest =>
            env.err.print("Use a suffix such as ^2~1 with up to 1000 steps.")
            env.exitcode(1)
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
        if reading_tag then
          match \exhaustive\ git.OpenRepository.tag_info(dir, tip)
          | let info: git.TagInfo => _tag_body(env, info)
          | None => None
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
        if inspecting then
          match \exhaustive\ git.OpenRepository.info(dir, tip)
          | let info: git.CommitInfo =>
            if op == "local-message-pin" then
              (let subject, let body) = info.message_parts()
              env.out.print(subject)
              env.out.write(body)
              return
            end
            if dates then
              _dates(env, info)
              return
            end
            let line = recover iso String end
            line .> append(info.id.hex) .> push(' ') .> append(info.tree.hex)
            for parent in info.parents.values() do
              line .> push(' ') .> append(parent.hex)
            end
            env.out.print(consume line)
            env.out.print(info.author)
            env.out.print(info.committer)
            env.out.write(info.message)
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
        if history or filtered then
          let limit =
            match _page_limit(args(4)?)
            | let n: USize => n
            else
              _invalid_limit(env)
              return
            end
          if op == "origins-pin" then
            let page =
              git.OpenRepository.line_origins(dir, tip, args(5)?, limit)
            _origins(env, dir, page, limit)
            return
          end
          if filtered then
            let result =
              git.OpenRepository.path_history(dir, tip, args(5)?, limit)
            _print_path_history(env, result)
            return
          end
          _print_log(env, git.OpenRepository.first_parent_log(dir, tip, limit))
          return
        end
        let path = args(4)?
        if exporting then
          let output = args(5)?
          if not path.at("dir=") or (path.size() == 4) or
            not output.at("out=") or (output.size() == 4)
          then
            env.err.print("Supply dir=PATH and out=DEST for a new directory.")
            env.exitcode(1)
            return
          end
          let dest = _destination(env, output.trim(4), true)
          match \exhaustive\ git.OpenRepository.export_directory(
            dir, tip, path.trim(4), dest)
          | None => None
          | git.InvalidRequest =>
            env.err.print(
              "Use dir=PATH for a nonempty relative directory path " +
              "without backslashes.")
            env.exitcode(1)
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
        match op
        | "includes" | "includes-pin" =>
          let ancestor =
            try git.ObjectId.from_hex(path)?
            else
              _invalid_id(env, "The ancestor ID")
              return
            end
          match \exhaustive\ git.OpenRepository.includes(dir, tip, ancestor)
          | let found: Bool =>
            env.out.print(if found then "included" else "absent" end)
          | let err: git.GitError => _fail(env, err)
          end
          return
        | "entry" | "entry-pin" =>
          if not path.at("path=") then _invalid_path(env); return end
          let found = git.OpenRepository.lookup_entry(dir, tip, path.trim(5))
          _entry(env, found)
          return
        | "entries" | "entries-pin" =>
          if not path.at("dir=") then _invalid_directory(env); return end
          _entries(env, git.OpenRepository.entries(dir, tip, path.trim(4)))
          return
        | "added" | "added-pin" =>
          if not path.at("dir=") then
            _invalid_directory(env)
            return
          end
          let added = git.OpenRepository.additions(dir, tip, path.trim(4))
          if added is git.InvalidRequest then _invalid_directory(env)
          else _added(env, added)
          end
          return
        end
        let result =
          match op
          | "file" | "file-pin" => git.OpenRepository.file(dir, tip, path)
          | "indexed" => git.OpenRepository.snapshot(dir, name)
          else git.OpenRepository.at_id(dir, name)
          end
        let contents =
          match \exhaustive\ result
          | let s: git.Snapshot => s.file(path)
          | let data: String => data
          | let err: git.GitError => err
          end
        match \exhaustive\ contents
        | let bytes: String => env.out.write(bytes)
        | git.InvalidRequest if (op == "file") or (op == "file-pin") =>
          _invalid_file(env)
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      if (op == "local") or (op == "pinned") or (op == "limited") or
        (op == "local-id")
      then
        if (op == "local-id") and ((args(1)? != op) or (args.size() != 4)) then
          error
        end
        let caps =
          recover val
            let rights: FileCaps = FileCaps
            rights.set(FileRead)
            rights.set(FileStat)
            if op != "limited" then rights.set(FileLookup) end
            rights
          end
        let root = FilePath(FileAuth(env.root), args(3)?, caps)
        if op == "local-id" then
          match \exhaustive\ git.OpenRepository.refs(root)
          | let names: Map[String, git.ObjectId] val =>
            try
              env.out.print(names(name)?.hex)
            else
              _fail(env, git.MissingRef)
            end
          | let err: git.GitError => _fail(env, err)
          end
          return
        end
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
      if (op == "offline") or (op == "offline-export") or
        (op == "offline-export-dir") or (op == "offline-tar") or
        (op == "offline-pack")
      then
        _open_pack(env, op, name)?
        return
      end
      let who = git.Signature("CI Bot", "ci@example.org", 1700000000)?
      if op == "create" then
        let files = _files(env)?
        let root = git.CreateBranch(name, files, who, "Publish docs\n")
        _send(env, check, root as git.Update)?
        return
      end
      let executable =
        if op == "edit-mode" then
          if (args.size() != 5) or not name.at("refs/heads/") then
            _fail(env, git.InvalidRequest)
            return
          end
          match args(4)?
          | "100644" => false
          | "100755" => true
          else
            env.err.print("Use mode 100644 or 100755.")
            env.exitcode(1)
            return
          end
        end
      let ad = ReadInput(env, "upload.refs", 8_388_608)?
      let remote =
        match \exhaustive\ git.Discover.upload(ad)
        | let r: git.Remote => r
        | let err: git.GitError => _fail(env, err); return
        end
      if op == "remote-head" then
        if (args(1)? != op) or (args.size() != 2) then error end
        match \exhaustive\ remote.head_target()
        | let target: String => env.out.print(target)
        | None => None
        | git.InvalidData => _fail(env, git.InvalidData)
        end
        return
      end
      if op == "want-refresh" then
        if check or shallow or (args.size() != 2) then error end
        let data = ReadInput.bundle(env)?
        match \exhaustive\ git.ReadBundle(data)
        | let saved: git.Repository =>
          match \exhaustive\ remote.refresh_bundle(saved)
          | git.RefsUnchanged => env.exitcode(2)
          | let all: git.FetchAll => env.out.write(all.body)
          | let err: git.GitError => _fail(env, err)
          end
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      if op == "bundle" then
        let request =
          match \exhaustive\ remote.fetch_all()
          | let all: git.FetchAll => all
          | let err: git.GitError => _fail(env, err); return
          end
        let response = ReadInput(env, "response", 67_108_872)?
        match \exhaustive\ request.finish_bundle(response)
        | let bundle: git.Bundle => SaveBundle(env, bundle)
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      if (op == "want-all") or (op == "all") or (op == "all-id") then
        let all = remote.fetch_all() as git.FetchAll
        if op == "want-all" then
          env.out.write(all.body)
          return
        end
        let repo = all.finish(ReadInput(env, "response")?) as git.Repository
        let view =
          if op == "all" then repo.snapshot(name) else repo.at_id(name) end
        let selected = view as git.Snapshot
        env.out.write(selected.file(args(3)?) as String)
        return
      end
      if op == "delete-branch-if" then
        if shallow then
          _fail(env, git.InvalidRequest)
          return
        end
        match _event_id(env, 3, "branch")
        | let expected: git.ObjectId =>
          match \exhaustive\ remote.delete_branch(name, expected)
          | let deletion: git.Update => _send(env, check, deletion)?
          | let err: git.GitError => _fail(env, err)
          end
        end
        return
      end
      if (op == "delete") or (op == "delete-if") then
        if ((op == "delete") and (args.size() != 3)) or
          ((op == "delete-if") and shallow)
        then
          _fail(env, git.InvalidRequest)
          return
        end
        match \exhaustive\ remote.delete_tag(name)
        | let deletion: git.Update =>
          if op == "delete-if" then
            match \exhaustive\ deletion.old_id
            | let id: git.ObjectId =>
              if not _matches_event(env, 3, id) then return end
            | None => _fail(env, git.InvalidData); return
            end
          end
          _send(env, check, deletion)?
        | let err: git.GitError => _fail(env, err)
        end
        return
      end
      let selection =
        if op.at("pin-") then
          remote.fetch_commit(name)
        else
          remote.fetch(name, if shallow then 1 else 0 end)
        end
      let fetch =
        match \exhaustive\ selection
        | let f: git.Fetch => f
        | let err: git.GitError => _fail(env, err); return
        end
      if (op == "want") or (op == "pin-want") then
        env.out.write(fetch.body)
        return
      end
      let guard =
        if op == "fast-forward" then
          let dest = args(3)?
          if not dest.at("refs/heads/") then
            _fail(env, git.InvalidRequest)
            return
          end
          let observed =
            try remote.refs(dest)?
            else
              _fail(env, git.MissingRef)
              return
            end
          if not _matches_event(env, 4, observed, "branch") then return end
          observed
        end
      let result = fetch.finish(ReadInput(env, "response", 75_497_472)?)
      match result
      | let err: git.GitError =>
        env.err.print(err.string())
        env.exitcode(1)
        return
      end
      let snapshot = result as git.Snapshot
      match op
      | "export" | "limited-export" =>
        _export(env, snapshot, args(3)?, op == "export")
      | "read" => env.out.write(snapshot.file(args(3)?) as String)
      | "pin-info" =>
        env.out.print(snapshot.tip.hex + " " + snapshot.commit.hex)
      | "pin-read" =>
        match \exhaustive\ snapshot.file(args(3)?)
        | let bytes: String => env.out.write(bytes)
        | let err: git.GitError => _fail(env, err)
        end
      | "commit" => env.out.print(snapshot.commit.hex)
      | "fast-forward" =>
        let proposal = snapshot.fast_forward(args(3)?, guard as git.ObjectId)
        if proposal is git.Conflict then
          env.err.print("The proposed update is not a fast-forward.")
          env.exitcode(1)
          return
        end
        _replacement(env, check, proposal)?
      | "branch" =>
        if args.size() != 4 then _fail(env, git.InvalidRequest); return end
        _replacement(env, check, snapshot.create_branch(args(3)?))?
      | "edit-new-branch" =>
        if (args.size() < 6) or ((args.size() % 2) != 0) then
          _fail(env, git.InvalidRequest)
          return
        end
        let edits = Array[git.Edit]
        for file in _files(env, 4)?.values() do edits.push(file) end
        let proposal =
          snapshot.edit_new_branch(args(3)?, edits, who, "Update files\n")
        _replacement(env, check, proposal)?
      | "replace-tag-if" =>
        let observed =
          match \exhaustive\ remote.tag_ref(args(3)?)
          | let seen: git.TagRef => seen
          | let err: git.GitError => _fail(env, err); return
          end
        if not _matches_event(env, 4, observed.id) then return end
        _replacement(env, check, snapshot.replace_tag_with_commit(observed))?
      | "tag" => _send(env, check, snapshot.tag_commit(args(3)?) as git.Update)?
      | "annotate" =>
        let tag_name = args(3)?
        let annotation =
          snapshot.annotate(tag_name, who, _tag_message(tag_name))
        _send(env, check, annotation as git.Update)?
      | "atomic" | "atomic-if" =>
        if ((op == "atomic") and (args.size() != 5)) or
          not name.at("refs/heads/")
        then
          _fail(env, git.InvalidRequest)
          return
        end
        let prior = ReadInput(env, "old.refs", 8_388_608)?
        let old =
          match \exhaustive\ git.Discover.upload(prior)
          | let r: git.Remote => r
          | let err: git.GitError => _fail(env, err); return
          end
        let trigger =
          match \exhaustive\ old.tag_ref(args(4)?)
          | let seen: git.TagRef => seen
          | let err: git.GitError => _fail(env, err); return
          end
        if op == "atomic-if" then
          if not _matches_event(env, 5, trigger.id) then return end
        end
        let tag_name = args(3)?
        match \exhaustive\ snapshot.annotate_and_delete_tag(
          tag_name, who, _tag_message(tag_name), trigger)
        | let pair: git.AtomicTags => _send(env, check, pair)?
        | let err: git.GitError => _fail(env, err)
        end
      | "replace" =>
        let files = _files(env)?
        let result' = snapshot.replace_all_files(files, who, "Publish docs\n")
        _replacement(env, check, result')?
      | "rotate" =>
        if (args.size() != 4) or not name.at("refs/heads/") then
          _fail(env, git.InvalidRequest)
          return
        end
        let version = args(3)?
        if not version.at("version=") then
          _fail(env, git.InvalidRequest)
          return
        end
        match \exhaustive\ RotateReleaseNotes(snapshot, version.trim(8), who)
        | ArchiveExists =>
          env.err.print(ArchiveExists.string())
          env.exitcode(1)
        | let update: git.Update => _send(env, check, update)?
        | let err: git.GitError => _fail(env, err)
        end
      | "remove-symlink" =>
        if args.size() != 4 then error end
        let link = git.Remove.symlink(args(3)?)
        _replacement(env, check, snapshot.edit([link], who, "Remove link\n"))?
      | "edit-mode" | "edit" | "replay" =>
        let data =
          try ReadInput(env, "value", 67_108_864)?
          else
            env.err.print("Cannot read value. Check the file and 64 MiB limit.")
            env.exitcode(1)
            return
          end
        match executable
        | let mode: Bool =>
          let file = git.Put.with_executable(args(3)?, data, mode)
          let proposal = snapshot.edit([file], who, "Update file\n")
          _replacement(env, check, proposal)?
          return
        end
        let edits: Array[git.Edit] = [git.Put(args(3)?, data)]
        if (args.size() > 4) and (args(4)? != "") then
          edits.push(git.Remove(args(4)?))
        end
        let message = "Update release files\n"
        let update =
          if op == "edit" then
            snapshot.edit(edits, who, message)
          else
            let prior = ReadInput(env, "old.refs")?
            let old = git.Discover.upload(prior) as git.Remote
            let request = old.fetch(name) as git.Fetch
            let response = ReadInput(env, "old.response")?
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

  fun _select_pack(env: Env) =>
    let ids = Array[git.ObjectId](env.args.size() - 2)
    for (i, text) in env.args.pairs() do
      if i < 2 then continue end
      try ids.push(git.ObjectId.from_hex(text)?)
      else
        _invalid_id(env, "Each object ID")
        return
      end
    end
    let source =
      match \exhaustive\ _pack_repository(env)
      | let repo: git.Repository => repo
      | let err: git.GitError => return _fail(env, err)
      | None => return
      end
    let objects = Array[git.GitObject](ids.size())
    for id in ids.values() do
      match \exhaustive\ source.read_object(id)
      | let obj: git.GitObject => objects.push(obj)
      | let err: git.GitError => return _fail(env, err)
      end
    end
    _write_pack(env, objects)

  fun _write_pack(env: Env, objects: Array[git.GitObject] box) =>
    match \exhaustive\ git.WritePack(objects)
    | let pack: String => env.out.write(pack)
    | git.InvalidRequest =>
      env.err.print("Supply distinct object IDs. The limit is 100,000 objects.")
      env.exitcode(1)
    | git.InvalidData =>
      env.err.print("The selected objects exceed a pack limit.")
      env.exitcode(1)
    end

  fun _pick_commit(env: Env, source: String, onto: String, dir: FilePath) =>
    try
      let picked = git.ObjectId.from_hex(source)?
      let parent = git.ObjectId.from_hex(onto)?
      match \exhaustive\ _PickCommit(dir, picked, parent)
      | let objects: Array[git.GitObject] val => _write_pack(env, objects)
      | let conflict: git.PathConflict =>
        env.err.print(conflict.string())
        env.exitcode(2)
      | None =>
        env.err.print("The pick would leave the tree unchanged.")
        env.exitcode(3)
      | let err: git.GitError => _fail(env, err)
      | let reason: String =>
        env.err.print(reason)
        env.exitcode(1)
      end
    else
      _invalid_id(env, "Each commit ID")
    end

  fun _commit_tree(env: Env, op: String) =>
    let parents = Array[git.ObjectId](env.args.size() - 3)
    let tree =
      try
        let id = git.ObjectId.from_hex(env.args(2)?)?
        for (i, text) in env.args.pairs() do
          if i >= 3 then parents.push(git.ObjectId.from_hex(text)?) end
        end
        id
      else
        _invalid_id(env, "Each tree or parent ID")
        return
      end
    let message =
      try ReadInput(env, "commit.message", 67_108_864)?
      else
        env.err.print("Cannot read commit.message. The limit is 64 MiB.")
        env.exitcode(1)
        return
      end
    try
      let offsets = op == "commit-tree-offsets"
      let stored = op == "commit-tree-author"
      let author =
        if stored then
          try git.Signature.from_header(ReadInput(env, "commit.author", 2078)?)?
          else
            env.err.print("Cannot read or parse commit.author.")
            env.exitcode(1)
            return
          end
        elseif offsets then
          git.Signature.with_offset_minutes(
            "CI Bot", "ci@example.org", 1700000000, -210)?
        else
          git.Signature("CI Bot", "ci@example.org", 1700000000)?
        end
      let committer =
        if stored then
          git.Signature("CI Bot", "ci@example.org", 1700000000)?
        elseif offsets then
          git.Signature.with_offset_minutes(
            "CI Bot", "ci@example.org", 1700000000, 345)?
        end
      let obj = git.CommitTree(tree, parents, author, message, committer)
      env.out.write((obj as git.GitObject).body)
    else
      env.err.print("Invalid commit. Check parents, message and body size.")
      env.exitcode(1)
    end

  fun _index_pack(env: Env) =>
    try
      match \exhaustive\ git.IndexPack(ReadInput.pack(env)?)
      | let index: git.PackIndex =>
        env.err.print(index.basename)
        env.out.write(index.bytes)
      | git.InvalidData =>
        env.err.print(
          "The pack is malformed, unsupported or exceeds a processing limit.")
        env.exitcode(1)
      end
    else
      env.err.print("Cannot read objects.pack. Check the path and size.")
      env.exitcode(1)
    end

  fun _object_kind(text: String): git.ObjectKind ? =>
    match text
    | "commit" => git.CommitKind
    | "tree" => git.TreeKind
    | "blob" => git.BlobKind
    | "tag" => git.TagKind
    else error
    end

  fun _make_tag(env: Env) =>
    let kind =
      try _object_kind(env.args(2)?)?
      else
        env.err.print("Use blob, tree, commit or tag for the target kind.")
        env.exitcode(1)
        return
      end
    let id =
      try git.ObjectId.from_hex(env.args(3)?)?
      else
        _invalid_id(env, "The target ID")
        return
      end
    let message =
      try ReadInput(env, "tag.message", 67_108_864)?
      else
        env.err.print("Cannot read tag.message. The limit is 64 MiB.")
        env.exitcode(1)
        return
      end
    try
      let who = git.Signature("CI Bot", "ci@example.org", 1700000000)?
      let obj =
        git.WriteTag(id, kind, env.args(4)?, who, message) as git.GitObject
      env.out.write(obj.body)
    else
      env.err.print("Invalid tag. Check the full tag ref and body size.")
      env.exitcode(1)
    end

  fun _from_body(env: Env, op: String) ? =>
    let kind: git.ObjectKind =
      try
        let args = env.args
        if (args(1)? != op) or (args.size() != 3) then error end
        _object_kind(args(2)?)?
      else
        env.err.print("Run " + op + " with blob, tree, commit or tag.")
        env.exitcode(1)
        return
      end
    let body =
      try ReadInput(env, "object.body", 67_108_864)?
      else
        env.err.print("Cannot read object.body. The limit is 64 MiB.")
        env.exitcode(1)
        return
      end
    if op == "hash-object" then
      env.out.print(git.ObjectId.from_body(kind, body)?.hex)
    else
      match \exhaustive\ git.GitObject.from_body(kind, body)?.loose_bytes()
      | let bytes: String => env.out.write(bytes)
      | git.InvalidData =>
        env.err.print("The compressed object exceeds 64 MiB.")
        env.exitcode(1)
      end
    end

  fun _loose_file(env: Env, tip: String, path: String) =>
    let objects = Array[git.GitObject](env.args.size() - 3)
    var encoded: USize = 67_108_864
    var decoded: USize = 134_217_728
    for (i, text) in env.args.pairs() do
      if (i < 2) or (i == 3) then continue end
      let id =
        try git.ObjectId.from_hex(text)?
        else
          _invalid_id(env, "Each object ID")
          return
        end
      let bytes =
        try ReadInput(env, id.hex + ".zlib", encoded)?
        else
          env.err.print("Cannot read a loose object within the 64 MiB limit.")
          env.exitcode(1)
          return
        end
      encoded = encoded - bytes.size()
      let obj =
        try git.GitObject.from_loose(bytes)?
        else
          env.err.print("Cannot decode a loose object.")
          env.exitcode(1)
          return
        end
      if obj.id != id then
        env.err.print("The loose object ID does not match the filename.")
        env.exitcode(1)
        return
      end
      if obj.body.size() > decoded then
        env.err.print("The selected bodies exceed 128 MiB.")
        env.exitcode(1)
        return
      end
      decoded = decoded - obj.body.size()
      objects.push(obj)
    end
    match \exhaustive\ git.OpenRepository.from_objects(objects)
    | let repo: git.Repository =>
      match \exhaustive\ repo.at_id(tip)
      | let view: git.Snapshot =>
        match \exhaustive\ view.file(path)
        | let body: String => env.out.write(body)
        | git.InvalidRequest => _invalid_file(env)
        | let err: git.GitError => _fail(env, err)
        end
      | let err: git.GitError => _fail(env, err)
      end
    | git.InvalidRequest =>
      env.err.print("Supply distinct object IDs.")
      env.exitcode(1)
    | git.InvalidData => _fail(env, git.InvalidData)
    end

  fun _decode_loose(env: Env) =>
    try
      if (env.args.size() != 2) or (env.args(1)? != "decode-loose") then
        env.err.print("Run decode-loose with no arguments.")
        env.exitcode(1)
        return
      end
      let data = ReadInput(env, "object.zlib", 67_108_864)?
      _object_body(env, git.GitObject.from_loose(data)?)
    else
      env.err.print("Cannot decode object.zlib. The input limit is 64 MiB.")
      env.exitcode(1)
    end

  fun _apply_hunks(env: Env, backwards: Bool) =>
    let source = if backwards then "after" else "before" end
    try
      let base = ReadInput(env, source, 16_777_216)?
      let patch = ReadInput(env, "hunks", 41_943_040)?
      let result =
        if backwards then git.ApplyHunks.reverse(base, patch)
        else git.ApplyHunks(base, patch)
        end
      match \exhaustive\ result
      | let body: String => env.out.write(body)
      | git.InvalidData =>
        env.err.print("Cannot apply hunks. Check format, base and limits.")
        env.exitcode(1)
      end
    else
      env.err.print(
        "Cannot read " + source + " or hunks. Limits are 16 and 40 MiB.")
      env.exitcode(1)
    end

  fun _merge_lines(env: Env) =>
    try
      let base = ReadInput(env, "base", 16_777_216)?
      let left = ReadInput(env, "left", 16_777_216)?
      let right = ReadInput(env, "right", 16_777_216)?
      match \exhaustive\ git.MergeLines(base, left, right)
      | let body: String => env.out.write(body)
      | git.LineConflict =>
        env.err.print(git.LineConflict.string())
        env.exitcode(2)
      | git.InvalidData =>
        env.err.print("Line merge exceeded a limit.")
        env.exitcode(1)
      end
    else
      env.err.print(
        "Cannot read base, left or right. The limit is 16 MiB each.")
      env.exitcode(1)
    end

  fun _compare_files(env: Env, op: String) =>
    try
      if (env.args(1)? != op) or (env.args.size() != 2) then
        env.err.print("Use " + op + " with no arguments.")
        env.exitcode(1)
        return
      end
      let before = ReadInput(env, "before", 16_777_216)?
      let after = ReadInput(env, "after", 16_777_216)?
      if op == "diff-check" then
        match \exhaustive\ git.DiffLines.check(before, after)
        | let issues: Array[git.LineIssue] val =>
          let out = recover iso String end
          for issue in issues.values() do
            out.append(issue.offset.string())
            if issue.trailing_whitespace then out.append(" trailing") end
            if issue.space_before_tab then out.append(" indent") end
            if issue.conflict_marker then out.append(" marker") end
            if issue.new_blank_at_end then out.append(" blank") end
            out.push(10)
          end
          env.out.write(consume out)
        | git.InvalidData =>
          env.err.print("Line comparison exceeded a limit.")
          env.exitcode(1)
        end
        return
      end
      if op == "similarity" then
        match \exhaustive\ git.BlobSimilarity(before, after)
        | let score: git.SimilarityScore =>
          env.out.print(score.percent().string())
        | git.InvalidData =>
          env.err.print("Cannot compare file contents.")
          env.exitcode(1)
        end
        return
      end
      let result =
        if op == "diff-hunks" then git.DiffLines.unified(before, after)
        elseif op == "diff-numstat" then git.DiffLines.numstat(before, after)
        elseif op == "diff-stat" then git.DiffLines.stats(before, after)
        else git.DiffLines(before, after)
        end
      match \exhaustive\ result
      | let data: String => env.out.write(data)
      | git.InvalidData =>
        env.err.print("Line comparison exceeded a limit.")
        env.exitcode(1)
      | None => None
      | git.BinaryDiff => env.out.print("-\t-")
      | let counts: git.LineStats =>
        env.out.print(
          counts.insertions.string() + "\t" + counts.deletions.string())
      | let changes: Array[git.LineChange] val =>
        let output = recover iso String end
        for change in changes.values() do
          let a = change.before
          let b = change.after
          output .> append(a.offset.string()) .> push(' ')
            .> append(a.count.string()) .> push(' ')
            .> append(b.offset.string()) .> push(' ')
            .> append(b.count.string()) .> push(10)
        end
        env.out.write(consume output)
      end
    else
      env.err.print("Cannot read before or after. The limit is 16 MiB each.")
      env.exitcode(1)
    end

  be _resume_origins(
    env: Env,
    dir: FilePath,
    cursor: git.OriginCursor,
    remaining: USize)
  =>
    let page = git.OpenRepository.resume_line_origins(dir, cursor, remaining)
    _origins(env, dir, page, remaining)

  fun _origins(
    env: Env,
    dir: FilePath,
    result: (git.LineOrigins | git.GitError),
    limit: USize)
  =>
    match \exhaustive\ result
    | let err: git.GitError => _fail(env, err)
    | let page: git.LineOrigins =>
      match page.next
      | let cursor: git.OriginCursor if page.edges < limit =>
        _resume_origins(env, dir, cursor, limit - page.edges)
        return
      end
      let out = recover iso String end
      for line in page.lines.values() do
        match \exhaustive\ line
        | let id: git.ObjectId => out.append(id.hex)
        | None => out.push('?')
        end
        out.push(10)
      end
      env.out.write(consume out)
    end

  fun _page_limit(arg: String): (USize | None) =>
    match _decimal(arg, 4)
    | let n: USize if (n > 0) and (n <= 1_000) => n
    end

  fun _decimal(arg: String, digits: USize): (USize | None) =>
    try
      if arg.size() > digits then return None end
      let n = arg.usize()?
      if arg == n.string() then n end
    end

  fun _counts(env: Env, value: (git.HistoryComparison | git.GitError)) =>
    match \exhaustive\ value
    | let result: git.HistoryComparison =>
      env.out.print(result.ahead.string() + " " + result.behind.string())
    | let err: git.GitError => _fail(env, err)
    end

  fun _history_ids(env: Env, value: (Array[git.ObjectId] val | git.GitError)) =>
    match \exhaustive\ value
    | let ids: Array[git.ObjectId] val => _print_ids(env, ids)
    | let err: git.GitError => _fail(env, err)
    end

  fun _print_path_history(env: Env, result: (git.PathHistory | git.GitError)) =>
    match \exhaustive\ result
    | let changes: git.PathHistory =>
      let output = recover iso String end
      for id in changes.changes.values() do
        output .> append(id.hex) .> push(10)
      end
      match changes.next_commit
      | let next: git.ObjectId =>
        output .> append("next=") .> append(next.hex) .> push(10)
      end
      env.out.write(consume output)
    | git.InvalidRequest =>
      env.err.print("Use a valid repository-relative path.")
      env.exitcode(1)
    | let err: git.GitError => _fail(env, err)
    end

  fun _pack_tags(env: Env, start: String, first: USize, prefix: String) =>
    let names = Map[String, git.ObjectId](env.args.size() - first)
    for (i, arg) in env.args.pairs() do
      if i < first then continue end
      try
        // A ref name can contain an equals sign.
        let split = arg.rfind("=")?.usize()
        let name = arg.trim(0, split)
        if names.contains(name) then error end
        names(name) = git.ObjectId.from_hex(arg.trim(split + 1))?
      else
        env.err.print("Supply each ref once as NAME=ID.")
        env.exitcode(1)
        return
      end
    end
    match \exhaustive\ _pack_repository(env)
    | let repo: git.Repository =>
      match \exhaustive\ repo.with_refs(names)
      | let named: git.Repository =>
        _tags(env, named.nearest_first_parent_tags(start, prefix))
      | git.InvalidRequest => _fail(env, git.InvalidRequest)
      end
    | let err: git.GitError => _fail(env, err)
    | None => None
    end

  fun _tags(env: Env, result: (git.TaggedCommit | None | git.GitError)) =>
    match \exhaustive\ result
    | let hit: git.TaggedCommit =>
      env.out.print(hit.commit.hex + " " + hit.distance.string())
      for name in hit.names.values() do env.out.print(name) end
    | None => None
    | let err: git.GitError => _fail(env, err)
    end

  fun _print_log(
    env: Env,
    result: (Array[git.CommitInfo] val | git.GitError))
  =>
    match \exhaustive\ result
    | let page: Array[git.CommitInfo] val =>
      let lines = recover iso String(page.size() * 41) end
      for item in page.values() do
        lines .> append(item.id.hex) .> push(10)
      end
      env.out.write(consume lines)
    | let err: git.GitError => _fail(env, err)
    end

  fun _invalid_limit(env: Env) =>
    env.err.print(
      "Use a limit from 1 to 1000 in decimal without leading zeros.")
    env.exitcode(1)

  fun _replacement(env: Env, check: Bool, result: (git.Update | git.GitError))
    ?
  =>
    match \exhaustive\ result
    | let proposal: git.Update => _send(env, check, proposal)?
    | let err: git.GitError =>
      env.err.print(err.string())
      let unchanged = not check and (err is git.NoChanges)
      env.exitcode(if unchanged then 2 else 1 end)
    end

  fun _objects(env: Env, dir: FilePath) =>
    let ids = Array[git.ObjectId]
    try
      for i in Range[USize].till(3, env.args.size()) do
        ids.push(git.ObjectId.from_hex(env.args(i)?)?)
      end
    else
      _invalid_id(env, "Each object ID")
      return
    end
    match \exhaustive\ git.OpenRepository.read_objects(dir, ids)
    | let items: Array[git.GitObject] val =>
      for item in items.values() do
        let kind = _kind_name(item.kind)
        let size = item.body.size().string()
        env.out.print(item.id.hex + " " + kind + " " + size)
        env.out.write(item.body)
        env.out.write("\n")
      end
    | let err: git.GitError => _fail(env, err)
    end

  fun _object_body(env: Env, obj: (git.GitObject | git.GitError)) =>
    match \exhaustive\ obj
    | let item: git.GitObject =>
      let kind = _kind_name(item.kind)
      env.out.print(kind + " " + item.body.size().string())
      env.out.write(item.body)
    | let err: git.GitError => _fail(env, err)
    end

  fun _kind_name(kind: git.ObjectKind): String =>
    match \exhaustive\ kind
    | git.CommitKind => "commit"
    | git.TreeKind => "tree"
    | git.BlobKind => "blob"
    | git.TagKind => "tag"
    end

  fun _tag_body(env: Env, info: git.TagInfo) =>
    let kind = _kind_name(info.target_kind)
    let data = recover iso String end
    data .> append("object ") .> append(info.target.hex) .> append("\ntype ")
    data .> append(kind) .> append("\ntag ") .> append(info.name) .> push(10)
    match info.tagger
    | let who: String => data .> append("tagger ") .> append(who) .> push(10)
    end
    data.push(10)
    env.out.write(consume data)
    env.out.write(info.message)

  fun _dates(env: Env, info: git.CommitInfo) =>
    match (info.author_time(), info.committer_time())
    | (let a: git.GitTime, let c: git.GitTime) =>
      for date in [a; c].values() do
        env.out.print(
          date.seconds.string() + " " + date.offset_minutes.string())
      end
    else _fail(env, git.InvalidData)
    end

  fun _matches_event(
    env: Env,
    index: USize,
    observed: git.ObjectId,
    kind: String = "tag")
    : Bool
  =>
    match \exhaustive\ _event_id(env, index, kind)
    | let expected: git.ObjectId =>
      if expected == observed then return true end
      _fail(env, git.StaleRef)
      false
    | None => false
    end

  fun _event_id(env: Env, index: USize, kind: String): (git.ObjectId | None) =>
    if env.args.size() != (index + 1) then
      env.err.print("Supply id=HEX as the last argument.")
      env.exitcode(1)
      return None
    end
    try
      let arg = env.args(index)?
      if not arg.at("id=") then error end
      git.ObjectId.from_hex(arg.trim(3))?
    else
      _invalid_id(env, "The direct " + kind + " ID (id=HEX)")
      None
    end

  fun _tag_message(tag_name: String): String =>
    "Version " + tag_name.trim("refs/tags/".size()) + "\n"

  fun _open_pack(env: Env, op: String, pin: String) ? =>
    let args = env.args
    let selected = op == "offline-export-dir"
    let archive = (op == "offline-tar") or (op == "offline-pack")
    let count: USize = if archive then 3 elseif selected then 5 else 4 end
    if (args(1)? != op) or (args.size() != count) then error end
    let last = args(count - 1)?
    if archive then
      try git.ObjectId.from_hex(pin)?
      else
        _invalid_id(env, "The commit ID")
        return
      end
    elseif (op != "offline") and
      (not last.at("out=") or (last.size() == 4))
    then
      error
    end
    let directory =
      if selected then
        let arg = args(3)?
        if not arg.at("dir=") or (arg.size() == 4) then error end
        arg.trim(4)
      end
    let pack =
      try
        ReadInput.pack(env)?
      else
        env.err.print("Cannot read objects.pack. Check the path and size.")
        env.exitcode(1)
        return
      end
    match \exhaustive\ git.ReadPack(pack, pin)
    | let err: git.GitError => _fail(env, err)
    | let saved: git.Snapshot =>
      if op == "offline" then
        match \exhaustive\ saved.file(last)
        | let bytes: String => env.out.write(bytes)
        | let err: git.GitError => _fail(env, err)
        end
      elseif saved.commit.hex != pin then
        env.err.print("Supply the commit ID for export. A tag ID is invalid.")
        env.exitcode(1)
      elseif archive then
        let result =
          if op == "offline-pack" then saved.pack_bytes()
          else saved.tar_bytes()
          end
        match \exhaustive\ result
        | let bytes: String => env.out.write(bytes)
        | let err: git.GitError => _fail(env, err)
        end
      else
        _export(env, saved, last.trim(4), true, directory)
      end
    end

  fun _tree_record(data: String, pos: USize)
    : (String, git.ObjectId, String, USize) ?
  =>
    if (data(pos + 6)? != ' ') or (data(pos + 47)? != 9) then error end
    let field = data.trim(pos, pos + 6)
    let mode: String = if field == "040000" then "40000" else field end
    let id = git.ObjectId.from_hex(data.trim(pos + 7, pos + 47))?
    let stop = data.find("\x00", (pos + 48).isize())?.usize()
    (mode, id, data.trim(pos + 48, stop), stop + 1)

  fun _parse_leaves(data: String): (Array[git.TreeLeaf] | None) ? =>
    let leaves = Array[git.TreeLeaf]
    var pos: USize = 0
    while pos < data.size() do
      if leaves.size() >= 100_000 then return None end
      (let mode, let id, let path, let after) = _tree_record(data, pos)?
      leaves.push(git.TreeLeaf(path, id, mode)?)
      pos = after
    end
    leaves

  fun _merge_leaves(env: Env, separate: Bool) =>
    let inputs = Array[Array[git.TreeLeaf]]
    for name in ["base.leaves"; "left.leaves"; "right.leaves"].values() do
      let data =
        try ReadInput(env, name, 25_165_824)?
        else
          env.err.print("Cannot read " + name + ". The limit is 24 MiB.")
          env.exitcode(1)
          return
        end
      try
        inputs.push(_parse_leaves(data)? as Array[git.TreeLeaf])
      else
        env.err.print("Invalid leaf listing in " + name + ".")
        env.exitcode(1)
        return
      end
    end
    try
      let merged =
        if separate then
          git.MergeLeaves.merge_modes(inputs(0)?, inputs(1)?, inputs(2)?)
        else
          git.MergeLeaves(inputs(0)?, inputs(1)?, inputs(2)?)
        end
      match \exhaustive\ merged
      | let result: Array[git.TreeLeaf] val => _leaves(env, result)
      | let conflict: git.PathConflict =>
        env.err.print(conflict.string())
        env.exitcode(2)
      | git.InvalidRequest => error
      end
    else
      env.err.print("Invalid leaf listing.")
      env.exitcode(1)
    end

  fun _from_paths(env: Env, op: String) =>
    let data =
      try ReadInput(env, "tree.paths", 25_165_824)?
      else
        env.err.print("Cannot read tree.paths. The limit is 24 MiB.")
        env.exitcode(1)
        return
      end
    try
      let leaves =
        match _parse_leaves(data)?
        | let items: Array[git.TreeLeaf] => items
        else
          env.err.print("Supply at most 100,000 leaves.")
          env.exitcode(1)
          return
        end
      if op == "make-index-v4" then
        env.out.write(git.WriteIndex.from_paths_v4(leaves) as String)
      elseif op == "make-index" then
        env.out.write(git.WriteIndex.from_paths(leaves) as String)
      else
        let trees = git.WriteTree.from_paths(leaves) as git.StagedTree
        _write_pack(env, trees.objects)
      end
    else
      env.err.print("Invalid tree paths. Check paths, modes, IDs and limits.")
      env.exitcode(1)
    end

  fun _make_tree(env: Env) =>
    let data =
      try ReadInput(env, "tree.entries", 67_108_864)?
      else
        env.err.print("Cannot read tree.entries. The limit is 64 MiB.")
        env.exitcode(1)
        return
      end
    let entries = Array[git.Entry]
    var pos: USize = 0
    try
      while pos < data.size() do
        if entries.size() >= 100_000 then
          env.err.print("Supply at most 100,000 entries.")
          env.exitcode(1)
          return
        end
        (let mode, let id, let name, let after) = _tree_record(data, pos)?
        entries.push(git.Entry(name, id, mode)?)
        pos = after
      end
      env.out.write((git.WriteTree(entries) as git.GitObject).body)
    else
      env.err.print("Invalid tree entries. Check names, modes and IDs.")
      env.exitcode(1)
    end

  fun _print_index(
    env: Env,
    result: (Array[git.IndexEntry] val | git.GitError))
  =>
    match \exhaustive\ result
    | let items: Array[git.IndexEntry] val =>
      var size = items.size() * 51
      for item in items.values() do size = size + item.path.size() end
      let output = recover iso String(size) end
      for item in items.values() do
        output .> append(item.mode) .> push(' ') .> append(item.id.hex)
        output .> push(' ') .> push('0' + item.stage) .> push(9)
        output .> append(item.path) .> push(0)
      end
      env.out.write(consume output)
    | let err: git.GitError => _fail(env, err)
    end

  fun _print_ids(env: Env, ids: Array[git.ObjectId] val) =>
    let lines = recover iso String(ids.size() * 41) end
    for id in ids.values() do lines .> append(id.hex) .> push(10) end
    env.out.write(consume lines)

  fun _pack_repository(env: Env): (git.Repository | git.InvalidData | None) =>
    try git.ReadPack.repository(ReadInput.pack(env)?)
    else
      env.err.print("Cannot read objects.pack. Check the path and size.")
      env.exitcode(1)
      None
    end

  fun _saved_object(env: Env, op: String, name: String) ? =>
    if (env.args.size() != 3) or (env.args(1)? != op) then error end
    let id =
      try git.ObjectId.from_hex(name)?
      else
        _invalid_id(env, "The object ID")
        return
      end
    let result =
      if op == "pack-object" then
        _pack_repository(env)
      else
        git.ReadBundle(ReadInput.bundle(env)?)
      end
    match \exhaustive\ result
    | None => None
    | let repo: git.Repository => _object_body(env, repo.read_object(id))
    | let err: git.GitError => _fail(env, err)
    end

  fun _open_bundle(env: Env, op: String, name: String) ? =>
    let data = ReadInput.bundle(env)?
    let saved =
      match \exhaustive\ git.ReadBundle(data)
      | let repo: git.Repository => repo
      | let err: git.GitError => _fail(env, err); return
      end
    let result =
      match op
      | "bundle-id" | "bundle-export" | "bundle-export-dir" | "bundle-added" =>
        saved.at_id(name)
      else saved.snapshot(name)
      end
    match \exhaustive\ result
    | let err: git.GitError => _fail(env, err)
    | let view: git.Snapshot =>
      match op
      | "bundle-added" =>
        if (env.args.size() != 4) or (env.args(1)? != op) or
          not env.args(3)?.at("dir=") or (view.commit.hex != name)
        then
          _fail(env, git.InvalidRequest)
          return
        end
        _added(env, view.additions(env.args(3)?.trim(4)))
      | "bundle-info" => env.out.print(view.tip.hex + " " + view.commit.hex)
      | "bundle-read" | "bundle-id" =>
        match \exhaustive\ view.file(env.args(3)?)
        | let bytes: String => env.out.write(bytes)
        | let err: git.GitError => _fail(env, err)
        end
      | "bundle-export" => _export(env, view, env.args(3)?, true)
      | "bundle-export-dir" =>
        let args = env.args
        if (args.size() != 5) or (args(1)? != op) or
          not args(3)?.at("dir=") or not args(4)?.at("out=") or
          (args(4)?.size() == 4) or (view.commit.hex != name)
        then
          _fail(env, git.InvalidRequest)
          return
        end
        _export(env, view, args(4)?.trim(4), true, args(3)?.trim(4))
      else error
      end
    end

  fun _tree_id(arg: String): (git.ObjectId | None) ? =>
    if arg != "empty" then git.ObjectId.from_hex(arg)? end

  fun _invalid_id(env: Env, label: String) =>
    env.err.print(
      label + " requires 40 lowercase hexadecimal digits. " +
      "The ID cannot be all zeros.")
    env.exitcode(1)

  fun _invalid_file(env: Env) =>
    env.err.print("Supply a valid path to a regular or executable file.")
    env.exitcode(1)

  fun _invalid_path(env: Env) =>
    env.err.print(
      "Use path=PATH with a nonempty relative path. " +
      "Each component before the last must name a directory.")
    env.exitcode(1)

  fun _invalid_directory(env: Env) =>
    env.err.print(
      "Use dir=PATH with a relative directory or dir= for the root.")
    env.exitcode(1)

  fun _indexed_dir(env: Env, path: String, seek: Bool = true): FilePath =>
    let rights =
      recover val
        let caps: FileCaps = FileCaps
        caps .> set(FileRead) .> set(FileStat) .> set(FileLookup)
        if seek then caps.set(FileSeek) end
        caps
      end
    FilePath(FileAuth(env.root), path, rights)

  fun _renames(
    env: Env,
    result: (Array[git.TreeChange] val | git.GitError),
    dir: FilePath,
    op: String)
  =>
    match \exhaustive\ result
    | let changes: Array[git.TreeChange] val =>
      let pairs =
        if op == "detect-renames" then
          git.OpenRepository.detect_renames(dir, changes)
        elseif op == "match-renames" then
          git.ExactRenames.prefer_basename(changes)
        else
          git.ExactRenames(changes)
        end
      match \exhaustive\ pairs
      | let err: git.GitError => _fail(env, err)
      | let rows: ReadSeq[git.RenameChange] val =>
        let out = recover iso String end
        for row in rows.values() do
          match \exhaustive\ row
          | let edit: git.EditedRename =>
            let percent = edit.score.percent()
            out.push('R')
            if percent < 100 then out.push('0') end
            out .> append(percent.string()) .> push(0)
            out .> append(edit.deletion.path) .> push(0)
            out .> append(edit.addition.path) .> push(0)
          | let move: git.ExactRename =>
            out .> append("R100\x00") .> append(move.deletion.path) .> push(0)
            out .> append(move.addition.path) .> push(0)
          | let change: git.TreeChange =>
            let status =
              match \exhaustive\ (change.before, change.after)
              | (None, _) => "A"
              | (_, None) => "D"
              | (let a: git.Entry, let b: git.Entry) =>
                if (a.mode == b.mode) or
                  (a.mode.at("100") and b.mode.at("100"))
                then "M"
                else "T"
                end
              end
            out .> append(status) .> push(0) .> append(change.path) .> push(0)
          end
        end
        env.out.write(consume out)
      end
    | let err: git.GitError => _fail(env, err)
    end

  fun _diff(env: Env, result: (Array[git.TreeChange] val | git.GitError)) =>
    match \exhaustive\ result
    | let changes: Array[git.TreeChange] val =>
      let output: String =
        recover val
          let out = String
          for change in changes.values() do
            _field(out, change.before)
            _field(out, change.after)
            out .> append(change.path) .> push(0)
          end
          out
        end
      env.out.write(output)
    | let err: git.GitError => _fail(env, err)
    end

  fun tag _field(out: String ref, item: (git.Entry | None)) =>
    match item
    | let entry: git.Entry =>
      out .> append(entry.mode) .> push(' ') .> append(entry.id.hex)
    end
    out.push(0)

  fun _parse_object(env: Env, result: (git.GitObject | git.GitError)) =>
    match \exhaustive\ result
    | let obj: git.GitObject =>
      match \exhaustive\ obj.parse()
      | let commit: git.CommitInfo => env.out.print(commit.tree.hex)
      | let annotation: git.TagInfo => env.out.print(annotation.target.hex)
      | let tree: Array[git.Entry] val => _entries(env, tree)
      | let blob: String => env.out.print(blob.size().string())
      | git.InvalidData => _fail(env, git.InvalidData)
      end
    | let err: git.GitError => _fail(env, err)
    end

  fun _read_tree(env: Env, op: String, name: String) ? =>
    let args = env.args
    let packed = op.at("pack-")
    let command = if packed then op.trim(5) else op end
    let pos: USize = if packed then 3 else 4 end
    let count = if command == "tree-leaves" then pos else pos + 1 end
    if (args(1)? != op) or (args.size() != count) then error end
    let id =
      try git.ObjectId.from_hex(name)?
      else
        _invalid_id(env, "The tree ID")
        return
      end
    let path =
      match command
      | "tree-leaves" => ""
      | "tree-entries" =>
        if not args(pos)?.at("dir=") then _invalid_directory(env); return end
        args(pos)?.trim(4)
      else
        if not args(pos)?.at("path=") then _invalid_path(env); return end
        args(pos)?.trim(5)
      end
    let store =
      if packed then
        match \exhaustive\ _pack_repository(env)
        | let repo: git.Repository => repo
        | let err: git.GitError => _fail(env, err); return
        | None => return
        end
      else
        _indexed_dir(env, args(3)?)
      end
    match command
    | "tree-leaves" =>
      _leaves(
        env,
        match \exhaustive\ store
        | let dir: FilePath => git.OpenRepository.tree_leaves(dir, id)
        | let repo: git.Repository => repo.tree_leaves(id)
        end)
    | "tree-entries" =>
      _entries(
        env,
        match \exhaustive\ store
        | let dir: FilePath => git.OpenRepository.tree_entries(dir, id, path)
        | let repo: git.Repository => repo.tree_entries(id, path)
        end)
    | "tree-entry" =>
      _entry(
        env,
        match \exhaustive\ store
        | let dir: FilePath =>
          git.OpenRepository.lookup_tree_entry(dir, id, path)
        | let repo: git.Repository => repo.lookup_tree_entry(id, path)
        end)
    | "tree-file" =>
      let result =
        match \exhaustive\ store
        | let dir: FilePath => git.OpenRepository.tree_file(dir, id, path)
        | let repo: git.Repository => repo.tree_file(id, path)
        end
      match \exhaustive\ result
      | let bytes: String => env.out.write(bytes)
      | git.InvalidRequest => _invalid_file(env)
      | let err: git.GitError => _fail(env, err)
      end
    end

  fun _leaves(env: Env, result: (Array[git.TreeLeaf] val | git.GitError)) =>
    match \exhaustive\ result
    | let items: Array[git.TreeLeaf] val =>
      let lines =
        recover iso
          var size = items.size() * 49
          for leaf in items.values() do size = size + leaf.path.size() end
          let out = String(size)
          for leaf in items.values() do
            _record(out, leaf.entry, leaf.path)
          end
          out
        end
      env.out.write(consume lines)
    | let err: git.GitError => _fail(env, err)
    end

  fun _entry(env: Env, result: (git.Entry | git.GitError)) =>
    match \exhaustive\ result
    | let item: git.Entry =>
      let mode = if item.mode == "40000" then "040000" else item.mode end
      env.out.print(mode + " " + item.id.hex)
    | git.InvalidRequest => _invalid_path(env)
    | let err: git.GitError => _fail(env, err)
    end

  fun tag _record(out: String ref, item: git.Entry, path: String) =>
    if item.mode == "40000" then out.push('0') end
    out .> append(item.mode) .> push(' ') .> append(item.id.hex) .> push(9)
    out .> append(path) .> push(0)

  fun _entries(env: Env, result: (Array[git.Entry] val | git.GitError)) =>
    match \exhaustive\ result
    | let entries: Array[git.Entry] val =>
      let lines =
        recover iso
          var size = entries.size() * 49
          for item in entries.values() do size = size + item.name.size() end
          let out = String(size)
          for item in entries.values() do
            _record(out, item, item.name)
          end
          out
        end
      env.out.write(consume lines)
    | git.InvalidRequest => _invalid_directory(env)
    | let err: git.GitError => _fail(env, err)
    end

  fun _added(env: Env, result: (Array[git.Addition] val | git.GitError)) =>
    match \exhaustive\ result
    | let added: Array[git.Addition] val =>
      let paths = recover iso String end
      for item in added.values() do
        paths .> append(item.path) .> push(0)
      end
      env.out.write(consume paths)
    | let err: git.GitError => _fail(env, err)
    end

  fun _fail(env: Env, err: git.GitError) =>
    env.err.print(err.string())
    env.exitcode(1)

  fun _destination(env: Env, output: String, chmod: Bool): FilePath =>
    let caps =
      recover val
        let rights: FileCaps = FileCaps
        rights.set(FileMkdir)
        rights.set(FileStat)
        rights.set(FileLookup)
        rights.set(FileCreate)
        rights.set(FileRead)
        rights.set(FileWrite)
        if chmod then rights.set(FileChmod) end
        rights
      end
    FilePath(FileAuth(env.root), output, caps)

  fun _export(
    env: Env,
    snapshot: git.Snapshot,
    output: String,
    chmod: Bool,
    directory: (String | None) = None)
  =>
    let dest = _destination(env, output, chmod)
    let result =
      match \exhaustive\ directory
      | let path: String => snapshot.export_directory(path, dest)
      | None => snapshot.export_to(dest)
      end
    match \exhaustive\ result
    | None => None
    | let err: git.GitError => _fail(env, err)
    end

  fun _files(env: Env, start: USize = 3): Array[git.Put] ? =>
    let files: Array[git.Put] = []
    var remaining: USize = 67_108_864
    var i = start
    while i < env.args.size() do
      let data = ReadInput(env, env.args(i + 1)?, remaining)?
      remaining = remaining - data.size()
      files.push(git.Put(env.args(i)?, data))
      i = i + 2
    end
    files

  fun _send(env: Env, check: Bool, update: (git.Update | git.AtomicTags)) ? =>
    let push =
      match \exhaustive\ update.push(ReadInput(env, "receive.refs", 8_388_608)?)
      | let p: git.Push => p
      | let err: git.GitError => _fail(env, err); return
      end
    if check then
      let reply =
        try ReadInput(env, "status", 8_388_608)?
        else
          _fail(env, git.UnknownOutcome)
          return
        end
      match \exhaustive\ push.finish(reply)
      | None => None
      | let err: git.GitError => _fail(env, err)
      end
    else
      env.out.write(push.body)
    end
