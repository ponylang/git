class val Update
  """
  A proposed change to one ref. A missing old ID means creation. A missing
  new ID means deletion. Preparing the change leaves the snapshot intact.
  """
  let name: String
  let old_id: (ObjectId | None)
  let new_id: (ObjectId | None)
  let _pack: String

  new val _create(
    ref_name: String,
    before: (ObjectId | None),
    after: (ObjectId | None),
    pack: String)
  =>
    name = ref_name
    old_id = before
    new_id = after
    _pack = pack

  fun push(advertisement: String): (Push | GitError) =>
    """
    Check the git-receive-pack advertisement from the same repository.
    Require the original ID even when deleting an annotated tag.
    """
    try
      let ad = _Advertisement(advertisement, "git-receive-pack")?
      if not ad.caps.contains("report-status") then return Unsupported end
      if (new_id is None) and not ad.caps.contains("delete-refs") then
        return Unsupported
      end
      let before =
        match \exhaustive\ old_id
        | let id: ObjectId =>
          if not ad.refs.contains(name) or (ad.refs(name)? != id) then
            return StaleRef
          end
          id.hex
        | None =>
          if ad.refs.contains(name) then return StaleRef end
          _Names.zero()
        end
      let after =
        match \exhaustive\ new_id
        | let id: ObjectId => id.hex
        | None => _Names.zero()
        end
      let command: String =
        before + " " + after + " " + name + "\x00report-status\n"
      Push._create(name, _Packet(command) + "0000" + _pack)
    else
      InvalidData
    end

class val Push
  """
  Send body to git-receive-pack with application/x-git-receive-pack-request.
  Check the response even when the HTTP status indicates success.
  """
  let body: String
  let _name: String

  new val _create(name: String, request: String) =>
    _name = name
    body = request

  fun finish(response: String): (None | Rejected | UnknownOutcome) =>
    """
    None means Git confirmed the update. If the reply is lost or malformed,
    fetch again and check the ref before deciding whether to retry.
    """
    try
      let input = _Packets(response)
      let unpack = input.read()? as String
      let status = input.read()? as String
      input.flush()?
      let prefix: String = "ng " + _name + " "
      if status.at(prefix) and (status.size() > prefix.size()) and
        unpack.at("unpack ") and (unpack.size() > 7)
      then
        Rejected
      elseif (unpack == "unpack ok") and (status == ("ok " + _name)) then
        None
      else
        UnknownOutcome
      end
    else
      UnknownOutcome
    end
