use "collections"
use "pony_test"

class \nodoc\ iso _TestBlobSimilarity is UnitTest
  fun name(): String => "git/blob-similarity"

  fun apply(h: TestHelper) ? =>
    _check(h, "", "", 60_000)?
    _check(h, "", "x", 0)?
    _check(h, "x", "x\n", 0)?
    let text = "a\r\nb\r\n"
    _check(h, text, text.clone(), 60_000)?
    _check(h, text, "b\r\na\r\n", 40_000)?
    _check(h, "a\nb\n", "b\na\n", 60_000)?
    _check(h, "a\r", "a", 0)?
    _check(h, "a\rb\n", "ab\n", 0)?
    _check(h, "a\r\nx", "a\r\n\x00", 0)?
    _check(h, "x\nab", "y\nab", 30_000)?
    _check(h, "a\n", "a\n12345", 17_142)?
    let run: String = "x".mul(63)
    _check(h, run + "a", run + "b", 0)?
    _check(h, run + "xa", run + "xb", 59_076)?
    _check(h, run + "xxa", run + "xxb", 58_181)?
    _check(h, run + "\r\n", run + "\n", 59_076)?
    let binary: String = "\r\n".mul(3999) + "a\x00"
    let late: String = "\r\n".mul(4000) + "\x00"
    _check(h, binary + "x\n", binary + "y\n", 59_970)?
    _check(h, late + "x\n", late + "y\n", 29_988)?
    // Different spans can share a bucket. Only the smaller total counts.
    _check(h, "\x00a\n", "a\na\n", 45_000)?
    _check(h, "example-29018\n", "example-1444305\n", 52_500)?
    // The fifth byte wraps the low word without changing the high word.
    _check(h, String.from_array([15; 127; 127; 127; 128; 10]), "\n", 10_000)?
    for i in Range[USize].till(0, 4) do
      for j in Range[USize].till(0, 4) do
        let a: String = "a\n".mul(i) + "bbb\nbbb\n"
        let b: String = "bbb\n" + "a\n".mul(j)
        let common = 4 + (2 * i.min(j))
        let points = (60_000 * common) / a.size().max(b.size())
        _check(h, a, b, points.u16())?
      end
    end

  fun _check(h: TestHelper, a: String, b: String, expected: U16) ? =>
    let key: String = a.size().string() + "/" + b.size().string()
    for (x, y) in [(a, b); (b, a)].values() do
      let score = BlobSimilarity(x, y) as SimilarityScore
      h.assert_eq[U16](expected, score.points, key)
      h.assert_eq[U8]((expected / 600).u8(), score.percent(), key)
    end

class \nodoc\ iso _TestSimilarityLimit is UnitTest
  fun name(): String => "git/blob-similarity/limits"

  fun apply(h: TestHelper) ? =>
    let limit: USize = 16_777_216
    let over: String = "x".mul(limit + 1)
    let exact = over.trim(0, limit)
    let less = exact.trim(64)
    h.assert_true(BlobSimilarity(over, over) is InvalidData)
    h.assert_true(BlobSimilarity(over, "") is InvalidData)
    h.assert_true(BlobSimilarity("", over) is InvalidData)
    for (x, y) in [(exact, less); (less, exact)].values() do
      let score = BlobSimilarity(x, y) as SimilarityScore
      h.assert_eq[U16](59_999, score.points)
      h.assert_eq[U8](99, score.percent())
    end
