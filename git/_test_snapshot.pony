use "files"
use "pony_test"

class \nodoc\ iso _TestHistory is UnitTest
  fun name(): String => "git/history"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let left = _Fixture.commit(tree, [], "left")?
    let right = _Fixture.commit(tree, [], "right")?
    let merge = _Fixture.commit(tree, [left; right], "merge")?
    let all: Array[_Object] val = recover val [tree; left; right; merge] end
    let snapshot = _Fixture.snapshot(merge, all)?
    let note: String =
      "object " + _Hex(right.id) + "\ntype commit\ntag v1\n\nv1"
    let annotated = _Object(4, note)?
    let tagged =
      _Fixture.snapshot(annotated, recover val [annotated; right; tree] end)?
    let who = Signature("Bot", "a@b", 1)?
    let put = Put("file", "contents")
    let branch = _Fixture.snapshot(right, recover val [right; tree] end)?
    h.assert_true(tagged.edit([put], who, "x") is InvalidRequest)
    h.assert_true(tagged.replace_all_files([put], who, "x") is InvalidRequest)
    h.assert_true(tagged.replay(branch, [put], who, "x") is InvalidRequest)
    h.assert_true(branch.replay(tagged, [put], who, "x") is InvalidRequest)
    h.assert_true(snapshot.includes(tagged.commit) as Bool)
    h.assert_false(snapshot.includes(tagged.tip) as Bool)
    let first = ObjectId.from_hex(_Hex(left.id))?
    h.assert_true(snapshot.includes(first) as Bool)
    let partial_merge =
      _Fixture.snapshot(merge, recover val [tree; left; merge] end)?
    h.assert_true(partial_merge.includes(first) as Bool)
    let other = ObjectId.from_hex(_Hex(right.id))?
    h.assert_true(snapshot.includes(snapshot.commit) as Bool)
    h.assert_true(snapshot.includes(other) as Bool)
    h.assert_false(_Fixture.snapshot(left, all)?.includes(other) as Bool)
    let partial' = _Fixture.snapshot(merge, recover val [tree; merge] end)?
    h.assert_true(partial'.includes(other) is MissingObject)

class \nodoc\ iso _TestEdit is UnitTest
  fun name(): String => "git/edit"

  fun apply(h: TestHelper) ? =>
    let who = Signature("Bot", "bot@example.org", 1)?
    try
      Signature("Bot\nparent x", "bot@example.org", 1)?
      h.fail("Accepted a newline in a header")
    end
    let blob = _Object(3, "text")?
    let tree = _Object(2, "100644 note\x00" + blob.id)?
    let head = _Fixture.commit(tree, [], "original")?
    let s = _Fixture.snapshot(head, recover val [head; tree; blob] end)?
    h.assert_eq[String]("text", s.file("note") as String)
    let entries = s.entries() as Array[Entry] val
    h.assert_eq[String]("text", s.blob(entries(0)?) as String)
    let next = _Object(3, "second")?
    let new_tree = _Object(2, "100644 note\x00" + next.id)?
    let child = _Fixture.commit(new_tree, [head], "update")?
    let objects: Array[_Object] val =
      recover val [child; new_tree; next; head; tree; blob] end
    let newer = _Fixture.snapshot(child, objects)?
    h.assert_eq[String]("second", newer.file("note") as String)
    h.assert_eq[String]("text", newer.blob(entries(0)?) as String)
    let tag_name = "refs/tags/new"
    let light = s.tag_commit(tag_name) as Update
    let annotated = s.annotate(tag_name, who, "msg") as Update
    for proposal in [light; annotated].values() do
      let existing = _Fixture.ad((proposal.new_id as ObjectId).hex, tag_name)
      h.assert_true(proposal.push(existing) is StaleRef)
    end
    let sub = _Object(2, "bad")?
    let root = _Object(2, "40000 dir\x00" + sub.id)?
    let tip = _Fixture.commit(root, [head], "dir")?
    let lost = _Fixture.snapshot(tip, recover val [head; root; tip] end)?
    let bad = _Fixture.snapshot(tip, recover val [head; root; tip; sub] end)?
    let edits: Array[Edit] = [Put("dir/x", "y")]
    h.assert_true(lost.entries("dir") is MissingObject)
    h.assert_true(bad.entries("dir") is InvalidData)
    h.assert_true(lost.edit(edits, who, "x") is MissingObject)
    let site = lost.replace_all_files([Put("dir/x", "y")], who, "x")
    h.assert_eq[String](lost.name, (site as Update).name)
    h.assert_true(bad.edit(edits, who, "x") is InvalidData)
    h.assert_true(lost.replay(s, edits, who, "x") is MissingObject)
    h.assert_true(bad.replay(s, edits, who, "x") is InvalidData)
    h.assert_true(s.file("absent") is MissingPath)
    h.assert_true(s.file("../note") is InvalidRequest)
    h.assert_true(s.edit([], who, "x") is NoChanges)
    let put = Put("note", "text")
    h.assert_true(s.edit([put], who, "x") is NoChanges)
    h.assert_true(s.edit([put; put], who, "x") is InvalidRequest)
    h.assert_true(s.edit([Remove("missing")], who, "x") is InvalidRequest)
    h.assert_true(s.edit([Put("note/x", "")], who, "x") is InvalidRequest)
    h.assert_true(s.edit([Put(".git/config", "")], who, "x") is InvalidRequest)
    let link = Remove.symlink("note")
    h.assert_true(s.edit([link], who, "x") is InvalidRequest)
    let links = _Object(2, "120000 note\x00" + blob.id)?
    let linked = _Fixture.commit(links, [head], "link")?
    let view = _Fixture.snapshot(linked, recover val [linked; links; blob] end)?
    h.assert_true(view.edit([Remove("note")], who, "x") is InvalidRequest)
    h.assert_true(view.edit([put], who, "x") is InvalidRequest)
    let through = Remove.symlink("note/child")
    h.assert_true(view.edit([through], who, "x") is InvalidRequest)
    let missing = Remove.symlink("missing")
    h.assert_true(view.edit([missing], who, "x") is InvalidRequest)
    let unlink = view.edit([link], who, "x") as Update
    h.assert_eq[String](view.name, unlink.name)
    let retry = view.replay(view, [link], who, "x") as Update
    h.assert_eq[String](
      (unlink.new_id as ObjectId).hex, (retry.new_id as ObjectId).hex)
    let inner = _Object(2, "100644 child\x00" + blob.id)?
    for (mode, target) in
      [ ("100644", blob); ("100755", blob); ("40000", inner)
        ("160000", head) ].values()
    do
      let other = _Object(2, mode + " note\x00" + target.id)?
      let replaced = _Fixture.commit(other, [linked], "replace")?
      let changed =
        _Fixture.snapshot(
          replaced,
          recover val [replaced; other; linked; links; head; inner; blob] end)?
      h.assert_true(changed.edit([link], who, "x") is InvalidRequest)
      h.assert_true(changed.replay(view, [link], who, "x") is Conflict)
    end
    let removal = s.edit([Remove("note")], who, "x") as Update
    h.assert_eq[String](s.name, removal.name)
    h.assert_true(s.tag_commit("refs/heads/no") is InvalidRequest)
    h.assert_true(s.annotate("refs/tags/ok", who, "") is InvalidRequest)
    let replace: Array[Edit] = [Put("note", "new")]
    h.assert_true(s.edit(replace, who, "x\x00y") is InvalidRequest)
    h.assert_true(s.annotate(tag_name, who, "x\x00y") is InvalidRequest)
    let proposed = s.edit(replace, who, "x") as Update
    h.assert_eq[String]("text", s.file("note") as String)
    h.assert_eq[String](s.commit.hex, (proposed.old_id as ObjectId).hex)
    h.assert_true(proposed.push(_Fixture.ad(_Hex(tree.id))) is StaleRef)

class \nodoc\ iso _TestReplay is UnitTest
  fun name(): String => "git/replay"

  fun apply(h: TestHelper) ? =>
    let who = Signature("Bot", "bot@example.org", 1)?
    let blob = _Object(3, "old")?
    let tree = _Object(2, "100644 a\x00" + blob.id)?
    let parent = _Fixture.commit(tree, [], "parent")?
    let old = _Fixture.snapshot(parent, recover val [blob; tree; parent] end)?
    let edit: Array[Edit] = [Put("a", "new")]
    let directory = _Object(2, "40000 dir\x00" + tree.id)?
    let before = _Fixture.commit(directory, [], "before")?
    let start_list: Array[_Object] val =
      recover val [before; directory; tree; blob] end
    let base_dir = _Fixture.snapshot(before, start_list)?
    let deletion = base_dir.edit([Remove("dir/a")], who, "x") as Update
    let empty_tree = _Object(2, "")?
    let expected: String =
      "tree " + _Hex(empty_tree.id) + "\nparent " + _Hex(before.id) +
      "\nauthor Bot <bot@example.org> 1 +0000\n" +
      "committer Bot <bot@example.org> 1 +0000\n\nx"
    h.assert_eq[String](
      _Hex(_Object(1, expected)?.id),
      (deletion.new_id as ObjectId).hex)
    let changed_blob = _Object(3, "change")?
    let files = _Object(2, "100644 a\x00" + changed_blob.id)?
    let dir = _Object(2, "40000 dir\x00" + files.id)?
    let next = _Fixture.commit(dir, [before], "after")?
    let after_list: Array[_Object] val =
      recover val [before; next; dir; files; changed_blob] end
    let after = _Fixture.snapshot(next, after_list)?
    let inner: Array[Edit] = [Put("dir/a", "x")]
    h.assert_true(after.replay(base_dir, inner, who, "x") is Conflict)
    let mode = _Object(2, "100755 a\x00" + blob.id)?
    let head = _Fixture.commit(mode, [parent], "chmod")?
    let objects: Array[_Object] val =
      recover val [blob; tree; parent; mode; head] end
    let fresh = _Fixture.snapshot(head, objects)?
    h.assert_true(fresh.replay(old, edit, who, "x") is Conflict)
    h.assert_true(old.replay(fresh, edit, who, "x") is Conflict)
    let independent = _Fixture.commit(tree, [], "different root")?
    let subset: Array[_Object] val = recover val [blob; tree; independent] end
    let orphan = _Fixture.snapshot(independent, subset)?
    h.assert_true(orphan.replay(old, edit, who, "x") is Conflict)
    let child = _Fixture.commit(tree, [parent], "child")?
    let shallow = _Fixture.snapshot(child, recover val [blob; tree; child] end)?
    h.assert_true(shallow.replay(old, edit, who, "x") is MissingObject)
    let nested: Array[Edit] = [Put("a/b", "new")]
    let empty = _Object(2, "")?
    let start = _Fixture.commit(empty, [], "start")?
    let end' = _Fixture.commit(tree, [start], "add")?
    let all: Array[_Object] val =
      recover val [blob; tree; empty; start; end'] end
    let base = _Fixture.snapshot(start, all)?
    let changed = _Fixture.snapshot(end', all)?
    h.assert_true(changed.replay(base, nested, who, "x") is Conflict)
    h.assert_true(changed.replay(base, edit, who, "x") is Conflict)
    let other_blob = _Object(3, "content")?
    let other_tree = _Object(2, "100644 a\x00" + other_blob.id)?
    for replacement in [empty; other_tree].values() do
      let tip = _Fixture.commit(replacement, [parent], "replace")?
      let list: Array[_Object] val =
        recover val [parent; replacement; other_blob; tip] end
      let newer = _Fixture.snapshot(tip, list)?
      h.assert_true(newer.replay(old, edit, who, "x") is Conflict)
      h.assert_true(newer.replay(old, [Remove("a")], who, "x") is Conflict)
    end
    let pack = _WritePack(objects)?
    let cached = ReadPack(pack, old.commit.hex) as Snapshot
    h.assert_eq[String]("old", cached.file("a") as String)
    h.assert_true(cached.edit(edit, who, "x") is InvalidRequest)
    h.assert_true(fresh.replay(cached, edit, who, "x") is InvalidRequest)
    h.assert_true(ReadPack(pack, "ab") is InvalidRequest)
    h.assert_true(ReadPack(pack, _Hex(start.id)) is MissingObject)
    let ad = _Fixture.ad(old.commit.hex, "refs/heads/other")
    let remote = Discover.upload(ad) as Remote
    let fetch = remote.fetch("refs/heads/other") as Fetch
    let other = fetch.finish("0008NAK\n" + pack) as Snapshot
    h.assert_true(fresh.replay(other, edit, who, "x") is InvalidRequest)

class \nodoc\ iso _TestExport is UnitTest
  fun name(): String => "git/export"

  fun apply(h: TestHelper) ? =>
    let file = _Object(3, "abc")?
    let sub = _Object(2, "100644 file\x00" + file.id)?
    let tree = _Object(2, "40000 a\x00" + sub.id + "40000 b\x00" + sub.id)?
    let head = _Fixture.commit(tree, [], "repeat")?
    let list: Array[_Object] val = recover val [file; sub; tree; head] end
    let snapshot = _Fixture.snapshot(head, list)?
    let budget = tree.body.size() + (2 * (sub.body.size() + file.body.size()))
    h.assert_true(_Export(snapshot._store(), budget).collect(tree.id) is None)
    ifdef linux then
      let temp = FilePath.mkdtemp(FileAuth(h.env.root), "tmp.git.")?
      try
        _rights(h, temp, snapshot)?
      else
        error
      then
        h.assert_true(temp.remove())
      end
    end
    let exact = _Export(snapshot._store(), budget, 4)
    h.assert_true(exact.collect(tree.id) is None)
    let short = _Export(snapshot._store(), budget, 3)
    h.assert_true(short.collect(tree.id) is InvalidData)
    let plan = _Export(snapshot._store(), budget - 1)
    h.assert_true(plan.collect(tree.id) is InvalidData)
    let a: String = "100644 a\x00" + file.id
    let b: String = "100644 b\x00" + file.id
    for raw in [as String: a + a; b + a; "100666 a\x00" + file.id].values() do
      try
        _Tree(_Object(2, raw)?)?
        h.fail("Accepted an invalid tree")
      end
    end
    let long: String =
      recover val String.from_array(Array[U8].init(97, 4096)) end
    var path: String = "a"
    while path.size() < 127 do path = path + "/a" end
    h.assert_eq[USize](1, _Path.parts(long)?.size())
    h.assert_eq[USize](64, _Path.parts(path)?.size())
    for over in [as String: long + "a"; path + "/a"].values() do
      try
        _Path.parts(over)?
        h.fail("Accepted an oversized path")
      end
    end
    for name' in [".."; ".git"; "a/b"; "."; ""; ".GIT"].values() do
      let bad = _Object(2, "100644 " + name' + "\x00" + file.id)?
      try
        _Tree(bad)?
        h.fail("Accepted path " + name')
      end
    end

  fun _rights(h: TestHelper, temp: FilePath, snapshot: Snapshot) ? =>
    let prefix = temp.join("truncated")?
    let invalid = FilePath(FileAuth(h.env.root), prefix.path + "\x00path")
    h.assert_true(OpenRepository(invalid) is InvalidRequest)
    h.assert_true(snapshot.export_to(invalid) is ExportFailed)
    h.assert_false(prefix.exists())

    let full = temp.join("denied")?
    for missing in
      [ FileMkdir; FileStat; FileLookup; FileCreate; FileRead; FileWrite
        FileChmod].values()
    do
      let rights = recover val FileCaps .> all() .> unset(missing) end
      let target = temp.join("denied", rights)?
      h.assert_true(snapshot.export_to(target) is ExportFailed)
      h.assert_false(full.exists())
    end

    let empty = _Object(2, "")?
    let parent = _Object(2, "40000 dir\x00" + empty.id)?
    let a = _Fixture.commit(empty, [], "empty")?
    let b = _Fixture.commit(parent, [], "directories")?
    let list: Array[_Object] val = recover val [a; b; empty; parent] end
    let root = recover val FileCaps .> set(FileMkdir) .> set(FileStat) end
    let dirs =
      recover val
        FileCaps .> set(FileMkdir) .> set(FileStat) .> set(FileLookup)
      end
    let blank = _Fixture.snapshot(a, list)?
    let folders = _Fixture.snapshot(b, list)?
    h.assert_true(blank.export_to(temp.join("empty", root)?) is None)
    h.assert_true(temp.join("empty")?.exists())
    h.assert_true(folders.export_to(temp.join("dirs", dirs)?) is None)
    h.assert_true(temp.join("dirs/dir")?.exists())

class \nodoc\ iso _TestExportDirectory is UnitTest
  fun name(): String => "git/export-directory"

  fun apply(h: TestHelper) ? =>
    let data = _Object(3, "payload")?
    let files = _Object(2, "100644 file\x00" + data.id)?
    let link = _Object(2, "120000 link\x00" + data.id)?
    let module' = _Object(2, "160000 module\x00" + data.id)?
    let slash = _Object(2, "100644 a\\b\x00" + data.id)?
    let parent =
      _Object(2, "40000 child\x00" + files.id + "100644 extra\x00" + data.id)?
    let invalid = _Object(2, "not a tree listing")?
    let absent = _Object(2, "")?
    let items: String =
      "40000 a\\b\x00" + files.id + "40000 bad\x00" + invalid.id +
      "40000 dir\x00" + files.id + "40000 link\x00" + link.id +
      "40000 missing\x00" + absent.id + "40000 module\x00" + module'.id +
      "40000 parent\x00" + parent.id + "40000 slash\x00" + slash.id
    let tree = _Object(2, items)?
    let head = _Fixture.commit(tree, [], "choose")?
    let list: Array[_Object] val =
      recover val
        [head; tree; parent; data; files; link; module'; slash; invalid]
      end
    let s = _Fixture.snapshot(head, list)?
    h.assert_eq[String](files.id, s._directory("parent/child", 10) as String)
    h.assert_true(s._directory("parent/child", 9) is InvalidData)
    let listing = s.entries("a\\b") as Array[Entry] val
    h.assert_eq[String]("file", listing(0)?.name)
    h.assert_true(s.entries("unknown") is MissingPath)
    h.assert_true(s.entries("dir/file") is InvalidRequest)
    let temp = FilePath.mkdtemp(FileAuth(h.env.root), "tmp.git.")?
    try
      let dest = temp.join("chosen")?
      ifdef linux then
        for path in
          [ ""; "/dir"; "dir/"; "dir//nested"; "dir/.."; "."; "a\\b"
            "dir/file"; "dir/file/x"; "link/link"; "link/link/x"
            "module/module"].values()
        do
          h.assert_true(s.export_directory(path, dest) is InvalidRequest, path)
        end
        for path in ["link"; "module"; "slash"].values() do
          h.assert_true(s.export_directory(path, dest) is Unsupported, path)
        end
        h.assert_true(s.export_directory("bad", dest) is InvalidData)
        h.assert_true(s.export_directory("unknown", dest) is MissingPath)
        h.assert_true(s.export_directory("missing", dest) is MissingObject)
        h.assert_true(s.export_directory("missing/x", dest) is MissingObject)
        let rights = recover val FileCaps .> all() .> unset(FileChmod) end
        let limited = temp.join("chosen", rights)?
        h.assert_true(s.export_directory("dir", limited) is ExportFailed)
        h.assert_false(dest.exists())
        h.assert_true(s.export_directory("dir", dest) is None)
        h.assert_true(dest.join("file")?.exists())
        h.assert_true(s.export_directory("dir", dest) is ExportFailed)
      else
        h.assert_true(s.export_directory("dir", dest) is Unsupported)
        h.assert_false(dest.exists())
      end
    else
      error
    then
      h.assert_true(temp.remove())
    end

class \nodoc\ iso _TestSelectedDepth is UnitTest
  fun name(): String => "git/export-depth"

  fun apply(h: TestHelper) ? =>
    ifdef linux then
      let data = _Object(3, "")?
      var root = _Object(2, "100644 empty\x00" + data.id)?
      let list = recover iso [data; root] end
      var path = "a"
      var level: USize = 0
      while level < 64 do
        if level > 0 then path = path + "/a" end
        root = _Object(2, "40000 a\x00" + root.id)?
        list.push(root)
        level = level + 1
      end
      let head = _Fixture.commit(root, [], "deep")?
      list.push(head)
      let s = _Fixture.snapshot(head, consume list)?
      let temp = FilePath.mkdtemp(FileAuth(h.env.root), "tmp.git.")?
      try
        let dest = temp.join("last")?
        h.assert_true(s.export_to(dest) is Unsupported)
        h.assert_false(dest.exists())
        h.assert_true(s.export_directory(path, dest) is None)
        h.assert_true(dest.join("empty")?.exists())
      else
        error
      then
        h.assert_true(temp.remove())
      end
    end

class \nodoc\ iso _TestObjectId is UnitTest
  fun name(): String => "git/object-id"

  fun apply(h: TestHelper) ? =>
    let digits = "0123456789abcdef0123456789abcdef01234567"
    let id = ObjectId.from_hex(digits)?
    h.assert_eq[String](digits, id.hex)
    h.assert_true(id == ObjectId._create(_Hex.decode(digits)?))
    h.assert_true(id != ObjectId.from_hex("1" + digits.trim(1))?)
    for bad in
      [ as String: ""; digits.trim(1); digits + "0"; _Names.zero()
        digits.upper(); "A" + digits.trim(1); digits.trim(0, 39) + "g"
        digits.trim(0, 39) + "\x00"; digits.trim(0, 39) + "\n"
      ].values()
    do
      try
        ObjectId.from_hex(bad)?
        h.fail("Accepted an invalid object ID")
      end
    end
