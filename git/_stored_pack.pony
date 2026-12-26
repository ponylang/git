use "collections"

class val _StoredPack
  """
  Keep the encoded records and their decoding cost together. A delta
  costs both its instruction bytes and its result when the pack reopens.
  """
  let data: String
  let objects: _Objects
  let decoded: USize
  let blocks: USize

  new val read(bytes: String) ? =>
    data = bytes
    (objects, decoded, blocks) =
      recover val
        let budget: _Budget = _Budget
        let bytes' = budget.decoded
        let count = budget.streams.remaining()
        let store = _Pack(budget).read(bytes)?
        (store, bytes' - budget.decoded, count - budget.streams.remaining())
      end

  new val _create(bytes: String, store: _Objects, size: USize, count: USize) =>
    data = bytes
    objects = store
    decoded = size
    blocks = count

  fun val merge(incoming: _StoredPack, limits: _Budget box = _Budget)
    : _StoredPack ?
  =>
    let fresh = recover iso Array[_Object] end
    for (id, obj) in incoming.objects.pairs() do
      if objects.contains(id) then
        if not objects(id)?.matches(obj) then error end
      else
        fresh.push(obj)
      end
    end
    let total = objects.size() + fresh.size()
    let max_blocks = limits.streams.remaining()
    if (total > limits.objects) or (data.size() > limits.encoded) or
      (decoded > limits.decoded) or (blocks > max_blocks)
    then
      error
    end
    if fresh.size() == 0 then return this end
    let additions: Array[_Object] val = consume fresh
    let max_data = limits.encoded
    let max_size = limits.decoded
    let disjoint = additions.size() == incoming.objects.size()
    let capacity =
      if disjoint then
        let combined = data.size() + (incoming.data.size() - 32)
        if (combined > max_data) or
          ((decoded + incoming.decoded) > max_size) or
          ((blocks + incoming.blocks) > max_blocks)
        then
          error
        end
        combined
      else
        // Re-encoding makes the final size unknown.
        12
      end
    (let bytes, let merged, let used, let n) =
      recover val
        let out = _WritePack.header(total, capacity)
        out.append(data, 12, data.size() - 32)
        var size = decoded
        var count = blocks
        if disjoint then
          // Moving a self-contained sequence preserves all OFS distances.
          size = size + incoming.decoded
          count = count + incoming.blocks
          out.append(incoming.data, 12, incoming.data.size() - 32)
        else
          // Removing duplicates can invalidate distances and delta bases.
          let encoder: _Deflate = _Deflate
          for obj in additions.values() do
            size = size + obj.body.size()
            if size > max_size then error end
            let emitted = _WritePack.append(out, encoder, obj, max_data - 20)?
            count = count + emitted
            if count > max_blocks then error end
          end
        end
        out.append(_Sha1(out)?)
        let store = objects.clone()
        for obj in additions.values() do store(obj.id) = obj end
        (out, consume store, size, count)
      end
    _StoredPack._create(bytes, merged, used, n)

  fun has_tips(names: Map[String, ObjectId] val): Bool ? =>
    for id in names.values() do
      if not objects.contains(id._raw()?) then return false end
    end
    true
