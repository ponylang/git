use "collections"

primitive WritePack
  """
  Build a self-contained version 2 pack from an explicit selection.
  """

  fun apply(objects: Array[GitObject] box)
    : (String | InvalidRequest | InvalidData)
  =>
    """
    Write full records in the supplied order. Accept an empty array.
    Return InvalidRequest for repeated IDs or more than 100,000 objects.
    Return InvalidData if the bodies exceed 128 MiB in total or the pack
    exceeds 64 MiB or 200,000 DEFLATE blocks.

    This call compresses synchronously. It does not parse bodies or
    follow links. A selected commit can lack its tree in the new pack.
    Give the bytes only to callers who can read every selected object.
    """
    _write(objects)

  fun _write(
    objects: Array[GitObject] box,
    count: USize = _ObjectLimits.objects(),
    decoded: USize = _ObjectLimits.decoded(),
    encoded: USize = _ObjectLimits.encoded(),
    blocks: USize = _ObjectLimits.blocks())
    : (String | InvalidRequest | InvalidData)
  =>
    if objects.size() > count then return InvalidRequest end
    if encoded < 32 then return InvalidData end
    try
      let seen = Set[String](objects.size())
      let refs = recover iso Array[GitObject](objects.size()) end
      var remaining = decoded
      for obj in objects.values() do
        let before = seen.size()
        seen.set(obj.id.hex)
        if seen.size() == before then return InvalidRequest end
        remaining = remaining -? obj.body.size()
        refs.push(obj)
      end
      let selected: Array[GitObject] val = consume refs
      recover val
        let out = _WritePack.header(selected.size())
        let encoder: _Deflate = _Deflate
        var left = blocks
        for obj in selected.values() do
          let used =
            _WritePack.record(
              out, encoder, _KindCode(obj.kind), obj.body, encoded - 20)?
          left = left -? used
        end
        out.append(_Sha1(out)?)
        out
      end
    else
      InvalidData
    end
