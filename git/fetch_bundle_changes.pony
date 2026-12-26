use "collections"

class val FetchBundleChanges
  """
  Send body once to git-upload-pack on the trusted repository that
  supplied the saved bundle and the advertisement. Use protocol v0.
  This request retains the private cache. Give a transport only body,
  which can disclose up to 256 old HEAD and branch commit IDs.
  """
  let body: String
  let _base: _StoredPack
  let _names: Map[String, ObjectId] val
  let _wanted: Array[ObjectId] val
  let _offered: Array[String] val

  new val _create(
    saved: Bundle,
    names: Map[String, ObjectId] val,
    wanted: Array[ObjectId] val,
    caps: Set[String] val)
  =>
    _base = saved._stored()
    _names = names
    _wanted = wanted
    _offered = _Haves(saved, names)
    body = _Upload.request(wanted.values(), caps where haves = _offered)

  fun finish(response: String): (Bundle | GitError) =>
    """
    Check the reply and combine its objects with the saved pack.
    The result includes old objects even if the new refs omit them.
    Keep it private. The combined pack must contain all selected tips.
    On NAK the incoming pack must contain each requested tip.
    A missing required tip gives MissingObject. A later read can
    still fail if the server or the saved history was incomplete.
    """
    try
      (let bytes, let acknowledged) =
        match \exhaustive\ _Upload.reply(response, false, _offered)?
        | FetchRejected => return FetchRejected
        | (let data: String, let ack: Bool) => (data, ack)
        end
      let incoming = _StoredPack.read(bytes)?
      if not acknowledged then
        // Without a common base Git must send all requested tips.
        for id in _wanted.values() do
          if not incoming.objects.contains(id._raw()?) then
            return MissingObject
          end
        end
      end
      let pack = _base.merge(incoming)?
      if not pack.has_tips(_names)? then return MissingObject end
      Bundle._create(_names, pack)
    else
      InvalidData
    end

primitive _Haves
  fun apply(saved: Bundle, names: Map[String, ObjectId] val)
    : Array[String] val
  =>
    recover val _collect(saved, names) end

  fun _collect(saved: Bundle, names: Map[String, ObjectId] val)
    : Array[String] ref
  =>
    let old = saved.repository.refs
    let store = saved._stored().objects
    let result: Array[String] = Array[String]
    let seen = Set[String]
    // When the list fills, prefer likely ancestors of new tips.
    if names.contains("HEAD") then
      try _offer(old("HEAD")?, store, seen, result) end
    end
    for changed in [true; false].values() do
      for (name, id) in old.pairs() do
        if not name.at("refs/heads/") then continue end
        let tip = try names(name)? else continue end
        if changed == (tip != id) then
          _offer(id, store, seen, result)
          if result.size() == 256 then return result end
        end
      end
    end
    result

  fun _offer(
    id: ObjectId,
    store: _Objects,
    seen: Set[String],
    result: Array[String] ref)
  =>
    if seen.contains(id.hex) then return end
    seen.set(id.hex)
    try
      if store(id._raw()?)?.kind == 1 then result.push(id.hex) end
    end
