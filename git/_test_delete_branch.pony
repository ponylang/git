use "pony_test"

class \nodoc\ iso _TestDeleteBranch is UnitTest
  fun name(): String => "git/delete-branch"

  fun apply(h: TestHelper) ? =>
    let branch = "refs/heads/build/42"
    let hex: String = "1" + _Names.zero().trim(1)
    let id = ObjectId.from_hex(hex)?
    let other = ObjectId.from_hex("2" + hex.trim(1))?
    let ad = _Fixture.ad(hex, branch)
    let remote = Discover.upload(ad) as Remote
    for bad in ["HEAD"; "build"; "refs/tags/t"; "refs/heads/../x"].values() do
      h.assert_true(remote.delete_branch(bad, id) is InvalidRequest)
    end
    h.assert_true(remote.delete_branch("refs/heads/gone", id) is MissingRef)
    h.assert_true(remote.delete_branch(branch, other) is StaleRef)
    let proposal = remote.delete_branch(branch, id) as Update
    h.assert_true((proposal.old_id as ObjectId) == id)
    h.assert_true(proposal.new_id is None)
    h.assert_true(proposal.push(_Fixture.ad(hex)) is StaleRef)
    let moved = _Fixture.ad(other.hex, branch)
    h.assert_true(proposal.push(moved) is StaleRef)
    for cap in ["report-status"; "delete-refs"].values() do
      let packet = _Packet(hex + " " + branch + "\x00" + cap + "\n")
      h.assert_true(proposal.push(packet + "0000") is Unsupported)
    end
    let push = proposal.push(ad) as Push
    let cmd: String =
      hex + " " + _Names.zero() + " " + branch + "\x00report-status\n"
    h.assert_eq[String](_Packet(cmd) + "0000", push.body)
    let prefix = _Packet("unpack ok\n")
    let wrong = _Packet("ok refs/heads/main\n")
    h.assert_true(push.finish(prefix + wrong + "0000") is UnknownOutcome)
