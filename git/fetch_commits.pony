use "collections"

class val FetchCommits
  """
  Send body to git-upload-pack on the repository that supplied the refs.
  Use application/x-git-upload-pack-request and Git protocol v0.
  """
  let body: String
  let _pins: Array[ObjectId] val
  let _shallow: Bool

  new val _create(
    pins: Array[ObjectId] val,
    caps: Set[String] val,
    depth: U16)
  =>
    _pins = pins
    _shallow = depth > 0
    body = _Upload.request(pins.values(), caps, depth)

  fun finish(response: String): (Array[Snapshot] val | GitError) =>
    """
    Return detached snapshots in input order, including repeats.
    Each snapshot retains the shared object store. Require each commit
    and its root tree. After decoding, return the first error in input
    order without partial results. If a requested object in the pack
    is a tag, tree or blob, return Unsupported.
    A later path or parent lookup can still return MissingObject.
    """
    try
      let bytes =
        match \exhaustive\ _Upload.pack(response, _shallow)?
        | FetchRejected => return FetchRejected
        | let pack: String => pack
        end
      let store: _Objects = recover val _Pack.read(bytes)? end
      let views = recover iso Array[Snapshot](_pins.size()) end
      for id in _pins.values() do
        match \exhaustive\ _Read.snapshot("", id, store where peel = false)
        | let view: Snapshot => views.push(view)
        | let err: GitError => return err
        end
      end
      consume views
    else
      InvalidData
    end
