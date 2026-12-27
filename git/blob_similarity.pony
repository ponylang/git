class val SimilarityScore
  """
  A content similarity estimate. Even different bodies can score 100%.
  """
  let points: U16
    """The score for ranking candidates, from 0 through 60,000."""

  new val _create(value: U16) => points = value

  fun percent(): U8 =>
    """
    Return the whole percentage, rounded down.
    """
    (points / 600).u8()

primitive BlobSimilarity
  """
  Estimate the content similarity of two files for rename detection.
  """
  fun apply(before: String, after: String): (SimilarityScore | InvalidData) =>
    """
    Supply two raw bodies. Return InvalidData if either exceeds 16 MiB.
    Equal bodies get 60,000 points, including two empty files.

    For different bodies, the scorer compares byte counts of hashed
    spans. A span ends at LF, 64 counted bytes or the end of the file.
    In each file without a NUL in the first 8,000 bytes, the scorer
    skips CR before LF. It uses the larger original file size as the
    denominator and ignores attributes. Reordering lines can preserve
    the full score.

    Budget about 512 KiB per comparison of distinct nonempty bodies.
    Limit the number of comparisons in one behavior.
    """
    _score(before, after, None)

  fun _limit(): USize => 16_777_216

  fun _score(before: String, after: String, workspace: (_SpanCounts | None))
    : (SimilarityScore | InvalidData)
  =>
    let size = before.size().max(after.size())
    if size > _limit() then return InvalidData end
    if before == after then return SimilarityScore._create(60_000) end
    if (before.size() == 0) or (after.size() == 0) then
      return SimilarityScore._create(0)
    end
    try
      let counts =
        match workspace
        | let reuse: _SpanCounts => reuse
        else _SpanCounts
        end
      let common = counts.overlap(before, after)?
      SimilarityScore._create(((common.u64() * 60_000) / size.u64()).u16())
    else
      InvalidData
    end

primitive _BinaryBody
  fun apply(body: String): Bool => body.trim(0, 8000).contains("\x00")

class _SpanCounts
  embed _counts: Array[U32] = Array[U32].init(0, 107_927)
  let _touched: (Array[U32] | None)

  new create() => _touched = None

  new reusable() => _touched = Array[U32]

  fun ref overlap(before: String, after: String): U32 ? =>
    _scan(before, false)?
    let shared = _scan(after, true)?
    // Clearing every bucket is costly for thousands of small files.
    match _touched
    | let bins: Array[U32] =>
      for bin in bins.values() do _counts(bin.usize())? = 0 end
      bins.clear()
    end
    shared

  fun ref _scan(body: String, comparing: Bool): U32 ? =>
    let text = not _BinaryBody(body)
    var state: U64 = 0
    var length: U32 = 0
    var shared: U32 = 0
    for (i, byte) in body.array().pairs() do
      if text and (byte == 13) and ((i + 1) < body.size()) and
        (body(i + 1)? == 10)
      then
        continue
      end
      // Git rotates both words together but adds only to the low word.
      let rotated = state.rotl(7)
      let low = rotated.u32() + byte.u32()
      state = (rotated and 0xffff_ffff_0000_0000) or low.u64()
      length = length + 1
      if (byte == 10) or (length == 64) or ((i + 1) == body.size()) then
        let high = (state >> 32).u32()
        let index = ((low + (high * 97)) % _counts.size().u32()).usize()
        let available = _counts(index)?
        if comparing then
          // Each byte from the first body can contribute at most once.
          let used = length.min(available)
          _counts(index)? = available - used
          shared = shared + used
        else
          if available == 0 then
            match _touched
            | let bins: Array[U32] => bins.push(index.u32())
            end
          end
          _counts(index)? = available + length
        end
        state = 0
        length = 0
      end
    end
    shared
