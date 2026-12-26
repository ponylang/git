use "collections"
use "pony_test"

primitive \nodoc\ _Batch
  fun remote(hex: String): Remote ? =>
    let caps = "shallow allow-reachable-sha1-in-want"
    let ad = _Packet(hex + " HEAD\x00" + caps + "\n")
    Discover.upload(ad + "0000") as Remote

class \nodoc\ iso _TestBatchValidation is UnitTest
  fun name(): String => "git/batch-validation"

  fun apply(h: TestHelper) ? =>
    let root = _Object(2, "")?
    let one = _Fixture.commit(root, [], "one")?
    let id = _Hex(one.id)
    let any = _Batch.remote(id)?
    let limited = Discover.upload(_Fixture.ad(id)) as Remote
    let absent: String = "1" + _Names.zero().trim(1)
    h.assert_true(any.fetch_commits([]) is InvalidRequest)
    for bad in
      [ as String: ""; _Names.zero(); id.trim(1); id + "0"; id.upper()
        id.trim(0, 39) + "g"; "\x00" + id.trim(1)].values()
    do
      for ids in [[bad; id]; [id; bad; id]; [absent; bad]].values() do
        h.assert_true(any.fetch_commits(ids) is InvalidRequest)
        h.assert_true(limited.fetch_commits(ids) is InvalidRequest)
      end
    end

    let repeats = Array[String].init(id, 2048)
    let batch = any.fetch_commits(repeats) as FetchCommits
    h.assert_eq[String]((any.fetch_commit(id) as Fetch).body, batch.body)
    let pack = _WritePack(recover val [root; one] end)?
    let views = batch.finish("00000008NAK\n" + pack) as Array[Snapshot] val
    h.assert_eq[USize](2048, views.size())
    repeats.push(id)
    h.assert_true(any.fetch_commits(repeats) is InvalidRequest)

    let distinct = Array[String]
    for i in Range[USize].through(1, 2048) do
      let suffix = i.string()
      distinct.push(_Names.zero().trim(suffix.size()) + suffix)
    end
    let many = any.fetch_commits(distinct, 0) as FetchCommits
    h.assert_eq[USize]((50 * 2048) + 13, many.body.size())
    distinct.push(id)
    h.assert_true(any.fetch_commits(distinct) is InvalidRequest)

class \nodoc\ iso _TestBatchWants is UnitTest
  fun name(): String => "git/batch-wants"

  fun apply(h: TestHelper) ? =>
    let suffix = _Names.zero().trim(1)
    let direct: String = "1" + suffix
    let peeled: String = "2" + suffix
    let absent: String = "3" + suffix
    let ids: Array[String] = [direct; peeled; absent]
    let reachable = "allow-reachable-sha1-in-want"
    let opts: Array[String] =
      [""; "allow-tip-sha1-in-want"; reachable + "x"; reachable]
    for cap in opts.values() do
      for shallow in [true; false].values() do
        let extra = if shallow then " shallow" else "" end
        let first: String = direct + " refs/pull/1/head\x00" + cap + extra
        let ad: String =
          _Packet(first + "\n") + _Packet(direct + " refs/pull/2/head\n") +
          _Packet("4" + suffix + " refs/tags/v1\n") +
          _Packet(peeled + " refs/tags/v1^{}\n") +
          _Packet("shallow " + absent + "\n") + "0000"
        let server = Discover.upload(ad) as Remote
        for depth in [as U16: 0; 1; 2; 65535].values() do
          for a in ids.values() do
            for b in ids.values() do
              let request = server.fetch_commits([a; a; b], depth)
              let restricted =
                (cap != reachable) and
                  ((a == absent) or (b == absent))
              if restricted or ((depth > 0) and not shallow) then
                h.assert_true(request is Unsupported)
              else
                let options = if depth > 0 then " shallow" else "" end
                let next =
                  if a == b then "" else _Packet("want " + b + "\n") end
                let deepen =
                  if depth > 0 then _Packet("deepen " + depth.string() + "\n")
                  else ""
                  end
                h.assert_eq[String](
                  _Packet("want " + a + options + "\n") + next + deepen +
                    "00000009done\n",
                  (request as FetchCommits).body)
              end
            end
          end
        end
      end
    end

class \nodoc\ iso _TestBatchOrder is UnitTest
  fun name(): String => "git/batch-order"

  fun apply(h: TestHelper) ? =>
    let file = _Object(3, "base")?
    let note = _Object(3, "note")?
    let base = _Object(2, "100644 a\x00" + file.id)?
    let tree = _Object(2, "100644 a\x00" + note.id + "100644 b\x00" + file.id)?
    let parent = _Fixture.commit(base, [], "one")?
    let child = _Fixture.commit(tree, [parent], "two")?
    let other = _Fixture.commit(base, [], "other")?
    let a = _Hex(parent.id)
    let b = _Hex(child.id)
    let server = _Batch.remote(b)?
    let inputs: Array[String] = [b; a; b; a]
    let batch = server.fetch_commits(inputs) as FetchCommits
    inputs.clear()
    let pack =
      _WritePack(
        recover val [file; note; base; tree; parent; other; child] end)?
    let reply: String =
      _Packet("shallow " + b) + _Packet("shallow " + a) + "00000008NAK\n" +
        pack
    let views = batch.finish(reply) as Array[Snapshot] val
    h.assert_eq[USize](4, views.size())
    for (i, id) in [b; a; b; a].pairs() do
      let view = views(i)?
      h.assert_eq[String]("", view.name)
      h.assert_eq[String](id, view.commit.hex)
      h.assert_eq[String](id, view.tip.hex)
      h.assert_true(view._store() is views(0)?._store())
      let text = if id == a then "base" else "note" end
      h.assert_eq[String](text, view.file("a") as String)
    end
    let paths = views(0)?.additions() as Array[Addition] val
    h.assert_eq[USize](1, paths.size())
    h.assert_eq[String]("b", paths(0)?.path)
    let incomplete = _WritePack(recover val [file; note; tree; child] end)?
    let shallow: String = "00000008NAK\n" + incomplete
    let one = server.fetch_commits([b], 2) as FetchCommits
    let without = one.finish(shallow) as Array[Snapshot] val
    h.assert_true(without(0)?.additions() is MissingObject)
    h.assert_true(batch.finish(shallow) is MissingObject)
    let full = server.fetch_commits([a; b], 0) as FetchCommits
    h.assert_true(full.finish(reply) is InvalidData)
    h.assert_true(batch.finish("0008NAK\n" + pack) is InvalidData)
    h.assert_true(batch.finish(reply + "x") is InvalidData)
    h.assert_true(batch.finish(reply.trim(0, reply.size() - 1)) is InvalidData)

class \nodoc\ iso _TestBatchErrors is UnitTest
  fun name(): String => "git/batch-errors"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "abc")?
    let tree = _Object(2, "")?
    let tip = _Fixture.commit(tree, [], "tip")?
    let hex = _Hex(tip.id)
    let tag' = _Object(4, "object " + hex + "\ntype commit\ntag v1\n\nv1")?
    let missing = _Fixture.commit(tree, [], "absent")?
    let absent = _Object(2, "100644 a\x00" + blob.id)?
    let orphan = _Fixture.commit(absent, [], "missing tree")?
    let bad = _Fixture.commit(blob, [], "wrong kind")?
    let invalid = _Object(1, "invalid")?
    let broken = _Object(2, "malformed")?
    let lazy = _Fixture.commit(broken, [], "delayed")?
    let pack =
      _WritePack(
        recover val
          [blob; tree; tip; tag'; orphan; bad; invalid; broken; lazy]
        end)?
    let reply: String = "0008NAK\n" + pack
    let server = _Batch.remote(hex)?
    for item in [tag'; blob; tree].values() do
      let req =
        server.fetch_commits([hex; _Hex(item.id); _Hex(missing.id)], 0)
          as FetchCommits
      h.assert_true(req.finish(reply) is Unsupported)
    end
    for item in [missing; orphan].values() do
      let req =
        server.fetch_commits([hex; _Hex(item.id); _Hex(tag'.id)], 0)
          as FetchCommits
      h.assert_true(req.finish(reply) is MissingObject)
    end
    for item in [bad; invalid].values() do
      let req = server.fetch_commits([hex; _Hex(item.id)], 0) as FetchCommits
      h.assert_true(req.finish(reply) is InvalidData)
    end
    let two = server.fetch_commits([hex; _Hex(lazy.id)], 0) as FetchCommits
    let views = two.finish(reply) as Array[Snapshot] val
    h.assert_true(views(1)?.entries() is InvalidData)
