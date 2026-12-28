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
    _push(advertisement, None)

  fun _push(advertisement: String, deletion: (TagRef | None))
    : (Push | GitError)
  =>
    try
      let ad = _Advertisement(advertisement, "git-receive-pack")?
      if not ad.caps.contains("report-status") then return Unsupported end
      if ((new_id is None) or (deletion isnt None)) and
        not ad.caps.contains("delete-refs")
      then
        return Unsupported
      end
      if (deletion isnt None) and not ad.caps.contains("atomic") then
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
      let command: String = before + " " + after + " " + name
      match \exhaustive\ deletion
      | None =>
        let first = _Packet(command + "\x00report-status\n")
        Push._create(name, first + "0000" + _pack)
      | let tag': TagRef =>
        if not ad.refs.contains(tag'.name) or (ad.refs(tag'.name)? != tag'.id)
        then
          return StaleRef
        end
        let first = _Packet(command + "\x00report-status atomic\n")
        let second =
          _Packet(tag'.id.hex + " " + _Names.zero() + " " + tag'.name + "\n")
        Push._create(name, first + second + "0000" + _pack, tag'.name)
      end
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
  let _deleted: (String | None)

  new val _create(
    name: String,
    request: String,
    deleted: (String | None) = None)
  =>
    _deleted = deleted
    _name = name
    body = request

  fun finish(response: String): (None | Rejected | UnknownOutcome) =>
    """
    None means Git confirmed the update. If the reply is lost or malformed,
    check all affected refs in one discovery. An old value can still
    change if the server has not finished processing the push.
    """
    try
      let input = _Packets(response)
      let unpack = input.read()? as String
      if not unpack.at("unpack ") or (unpack.size() <= 7) then error end
      let first = input.read()? as String
      _line(unpack)?
      _line(first)?
      let ok =
        match \exhaustive\ _deleted
        | None => _status(first, _name)?
        | let other: String =>
          let second = input.read()? as String
          _line(second)?
          // A server can report either ref first. Require one report
          // per name and one outcome for the whole transaction.
          (let a, let b) =
            try (_status(first, _name)?, _status(second, other)?)
            else (_status(first, other)?, _status(second, _name)?)
            end
          if a != b then error end
          a
        end
      if input.read()? isnt None then error end
      // GitHub can send a second flush after the status report.
      if not input.done() and (input.rest() != "0000") then error end
      if not ok then Rejected
      elseif unpack == "unpack ok" then None
      else UnknownOutcome
      end
    else
      UnknownOutcome
    end

  fun _status(line: String, name: String): Bool ? =>
    if line == ("ok " + name) then return true end
    let prefix: String = "ng " + name + " "
    if line.at(prefix) and (line.size() > prefix.size()) then false
    else error
    end

  fun _line(data: String) ? =>
    if data.contains("\n") or data.contains("\r") or data.contains("\x00") then
      error
    end
