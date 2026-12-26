use "pony_test"
use "collections"

class \nodoc\ iso _TestBundle is UnitTest
  fun name(): String => "git/bundle"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "tagged")?
    let missing = _Object(3, "absent")?
    let tree = _Object(2, "100644 file\x00" + missing.id)?
    let parent = _Fixture.commit(tree, [], "parent")?
    let tip = _Fixture.commit(tree, [parent], "child")?
    let hex = _Hex(tip.id)
    let tag' = _Object(4, "object " + hex + "\ntype commit\ntag v1\n\nv1")?
    let label' = "refs/tags/v1"
    let raw = "refs/tags/raw"
    let first = _Packet(hex + " HEAD\x00shallow\n")
    let refs: String =
      first + _Packet(hex + " refs/heads/Main\n") +
      _Packet(_Hex(tag'.id) + " " + label' + "\n") +
      _Packet(hex + " " + label' + "^{}\n") +
      _Packet(_Hex(blob.id) + " " + raw + "\n") +
      _Packet(hex + " refs/pull/1/head\n")
    let remote = Discover.upload(refs + "0000") as Remote
    let request = remote.fetch_all() as FetchAll
    let pack = _WritePack(recover val [tree; tip; tag'; blob] end)?
    for nak in ["0007NAK"; "0008NAK\n"].values() do
      let response: String = nak + pack
      let bundle = request.finish_bundle(response) as Bundle
      h.assert_eq[USize](2, bundle.chunks.size())
      let header = bundle.chunks(0)? as String
      h.assert_true(header.at("# v2 git bundle\n"))
      h.assert_true(_Suffix(header, "\n\n"))
      h.assert_eq[String](pack, bundle.chunks(1)? as String)
      let reopened = ReadBundle(header + pack) as Repository
      let kept = ReadBundle.retain(header + pack) as Bundle
      h.assert_eq[String](pack, kept.chunks(1)? as String)
      let normal = request.finish(response) as Repository
      for repo in
        [normal; bundle.repository; reopened; kept.repository].values()
      do
        h.assert_eq[USize](4, repo.refs.size())
        h.assert_eq[String](hex, repo.refs("HEAD")?.hex)
        h.assert_eq[String](hex, repo.refs("refs/heads/Main")?.hex)
        h.assert_eq[String](_Hex(blob.id), repo.refs(raw)?.hex)
        h.assert_true(repo.snapshot(raw) is Unsupported)
        let source = repo.snapshot(label') as Snapshot
        h.assert_eq[String](_Hex(tag'.id), source.tip.hex)
        h.assert_eq[String](hex, source.commit.hex)
        h.assert_true(source.file("file") is MissingObject)
        let old = ObjectId._create(parent.id)
        h.assert_true(source.includes(old) is MissingObject)
      end
    end
    let ad: String = refs + _Packet("shallow " + hex + "\n") + "0000"
    let shallow = (Discover.upload(ad) as Remote).fetch_all() as FetchAll
    let full: String = "0007NAK" + pack
    h.assert_true(shallow.finish_bundle(full) is Unsupported)
    h.assert_eq[USize](4, (shallow.finish(full) as Repository).refs.size())
    h.assert_true(request.finish_bundle(pack) is InvalidData)
    h.assert_true(request.finish_bundle("0007ACK" + pack) is InvalidData)
    let partial_pack = _WritePack(recover val [tree; tip; tag'] end)?
    let absent: String = "0007NAK" + partial_pack
    h.assert_true(request.finish_bundle(absent) is MissingObject)
    let data = (request.finish_bundle(full) as Bundle).chunks(0)? as String
    h.assert_true(ReadBundle(data + partial_pack) is MissingObject)
    h.assert_true(ReadBundle.retain(data + partial_pack) is MissingObject)
    for i in Range[USize].till(0, pack.size()) do
      let short = pack.trim(0, i)
      h.assert_true(ReadBundle(data + short) is InvalidData)
      h.assert_true(ReadBundle.retain(data + short) is InvalidData)
      h.assert_true(request.finish_bundle("0007NAK" + short) is InvalidData)
    end
    let corrupt: String =
      pack.trim(0, pack.size() - 1) +
      String.from_array([pack(pack.size() - 1)? xor 1])
    for bad in [corrupt; pack + "x"].values() do
      h.assert_true(ReadBundle(data + bad) is InvalidData)
      h.assert_true(ReadBundle.retain(data + bad) is InvalidData)
      h.assert_true(request.finish_bundle("0007NAK" + bad) is InvalidData)
    end

class \nodoc\ iso _TestBundleHeader is UnitTest
  fun name(): String => "git/bundle-header"

  fun apply(h: TestHelper) ? =>
    let obj = _Object(2, "")?
    let pack = _WritePack(recover val [obj] end)?
    let id = _Hex(obj.id)
    let magic = "# v2 git bundle\n"
    let record: String = id + " HEAD\n"
    let tail: String = "\n" + pack
    let remote = "refs/remotes/topic./child"
    let line: String = id.upper() + " " + remote + "\n"
    for records in [record; line; line + record].values() do
      let repo = ReadBundle(magic + records + tail) as Repository
      for value in repo.refs.values() do
        h.assert_eq[String](id, value.hex)
      end
      h.assert_eq[Bool](records.contains(remote), repo.refs.contains(remote))
      h.assert_eq[Bool](records.contains("HEAD"), repo.refs.contains("HEAD"))
    end
    for invalid in
      [ as String: ""
        record + record
        line + line
        _Names.zero() + " HEAD\n"
        "z" + record.trim(1)
        record.trim(1)
        id + "\tHEAD\n"
        id + " refs/tags/.bad\n"
        id + " refs/tags/a.lock\n"
        id + " refs/tags/a^{}\n"
        id + " refs/heads/a\x00b\n"
        id + " refs/heads/a\rb\n"
        id + " invalid\n" ].values()
    do
      h.assert_true(ReadBundle(magic + invalid + tail) is InvalidData)
      h.assert_true(ReadBundle.retain(magic + invalid + tail) is InvalidData)
    end
    h.assert_true(ReadBundle(magic + record + pack) is InvalidData)
    h.assert_true(ReadBundle(record + tail) is InvalidData)
    let v3: String = "# v3 git bundle\n" + record + tail
    h.assert_true(ReadBundle(v3) is Unsupported)
    h.assert_true(ReadBundle.retain(v3) is Unsupported)
    h.assert_true(ReadBundle(magic + "-") is InvalidData)
    h.assert_true(ReadBundle(magic + "-" + id) is InvalidData)
    for prior in
      [ as String: record + "-" + id
        "-" + id + "x"
        "-" + _Names.zero()
        "-z" + id.trim(1) ].values()
    do
      let invalid: String = magic + prior + "\n" + record + tail
      h.assert_true(ReadBundle(invalid) is InvalidData)
    end
    let delta: String = magic + "-" + id + " prior\n" + record + tail
    h.assert_true(ReadBundle(delta) is Unsupported)
    h.assert_true(ReadBundle.retain(delta) is Unsupported)

class \nodoc\ iso _TestRefresh is UnitTest
  fun name(): String => "git/refresh-bundle"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let a = _Fixture.commit(tree, [], "a")?
    let b = _Fixture.commit(tree, [], "b")?
    let x = _Hex(a.id)
    let y = _Hex(b.id)
    let tag' = _Object(4, "object " + x + "\ntype commit\ntag v1\n\nv1")?
    let tag_id = _Hex(tag'.id)
    let pack = _WritePack(recover val [tree; a; b; tag'] end)?
    let header: String =
      "# v2 git bundle\n" + x + " HEAD\n" + x + " refs/heads/a\n" +
      x + " refs/heads/alias\n" + y + " refs/heads/b\n" +
      tag_id + " refs/tags/v1\n"
    let cache = ReadBundle.retain(header + "\n" + pack) as Bundle
    let saved = cache.repository
    let head = _Packet(x + " HEAD\x00shallow symref=HEAD:refs/heads/alias\n")
    let branches: String =
      _Packet(y + " refs/heads/b\n") + _Packet(x + " refs/heads/a\n")
    let alias' = _Packet(x + " refs/heads/alias\n")
    let version = _Packet(tag_id + " refs/tags/v1\n")
    let peeled = _Packet(x + " refs/tags/v1^{}\n")
    let pull = _Packet(y + " refs/pull/1/head\n")
    let refs: String = head + branches + alias' + version
    for records in [refs; refs + peeled + pull].values() do
      let ad = _remote(records)?
      h.assert_true(ad.refresh_bundle(saved) is RefsUnchanged)
      h.assert_true(ad.refresh_private_bundle(cache) is RefsUnchanged)
    end
    let extra =
      ReadBundle(header + x + " refs/remotes/r/a\n\n" + pack) as Repository
    let replacement = _remote(refs)?.refresh_bundle(extra) as FetchAll
    h.assert_true(replacement.body.size() > 0)
    let boundary = _Packet("shallow " + x + "\n")
    for records in [""; pull; pull + boundary].values() do
      let ad = _remote(records)?
      h.assert_true(ad.refresh_bundle(saved) is MissingRef)
      h.assert_true(ad.refresh_private_bundle(cache) is MissingRef)
    end
    let moved = _Packet(y + " HEAD\n")
    let added = _Packet(x + " refs/heads/new\n")
    for records in [refs; head; moved; added].values() do
      let shallow = _remote(records + boundary)?
      h.assert_true(shallow.refresh_bundle(saved) is Unsupported)
      h.assert_true(shallow.refresh_private_bundle(cache) is Unsupported)
    end
    // Moving an alias can leave the set of wanted IDs unchanged.
    for changed in
      [ as String: branches + alias' + version
        _Packet(y + " HEAD\n") + branches + alias' + version
        head + branches + version
        head + branches + _Packet(y + " refs/heads/alias\n") + version
        head + branches + _Packet(x + " refs/heads/Alias\n") + version
        head + branches + alias' + _Packet(x + " refs/tags/v1\n")
        refs + _Packet(y + " refs/tags/more\n")
      ].values()
    do
      let remote = _remote(changed)?
      let local = remote.refresh_private_bundle(cache) as Bundle
      h.assert_true(local._stored() is cache._stored())
      h.assert_true(remote.refresh_private_bundle(local) is RefsUnchanged)
      let fetch = remote.refresh_bundle(saved) as FetchAll
      h.assert_true(fetch.body == (remote.fetch_all() as FetchAll).body)
      let result = fetch.finish_bundle("0008NAK\n" + pack) as Bundle
      h.assert_true(remote.refresh_bundle(result.repository) is RefsUnchanged)
      h.assert_true(_remote(refs)?.refresh_bundle(saved) is RefsUnchanged)
    end

  fun _remote(records: String): Remote ? =>
    Discover.upload(records + "0000") as Remote
