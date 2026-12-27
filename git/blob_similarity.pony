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
    let size = before.size().max(after.size())
    if size > 16_777_216 then return InvalidData end
    if before == after then return SimilarityScore._create(60_000) end
    if (before.size() == 0) or (after.size() == 0) then
      return SimilarityScore._create(0)
    end
    try
      let common = _SpanCounts(before)?.overlap(after)?
      SimilarityScore._create(((common.u64() * 60_000) / size.u64()).u16())
    else
      InvalidData
    end

class _SpanCounts
  embed _counts: Array[U32] = Array[U32].init(0, 107_927)

  new create(body: String) ? => _scan(body, false)?

  fun ref overlap(body: String): U32 ? => _scan(body, true)?

  fun ref _scan(body: String, comparing: Bool): U32 ? =>
    let text = not body.trim(0, 8000).contains("\x00")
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
          _counts(index)? = available + length
        end
        state = 0
        length = 0
      end
    end
    shared
