use "collections"
use "pony_test"

class \nodoc\ iso _TestApplyHunks is UnitTest
  fun name(): String => "git/apply-hunks"

  fun apply(h: TestHelper) ? =>
    let marker = "\\ No newline at end of file\n"
    let pair = "@@ -1,1 +1,1 @@\n+a\n-a\n"
    h.assert_eq[String]("a\n", ApplyHunks("a\n", pair) as String)
    let insert = "@@ -0,0 +1 @@\n+x\n"
    let next = "@@ -0,0 +2 @@\n+y\n"
    let drop = "@@ -1 +2,0 @@\n-a\n"
    h.assert_eq[String](
      "x\ny\nother",
      ApplyHunks("a\nother", insert + next + drop) as String)
    let tail: String = insert + marker + "@@ -1 +1,0 @@\n-a\n"
    h.assert_eq[String]("x", ApplyHunks("a\n", tail) as String)
    h.assert_eq[String]("x\n", ApplyHunks("", insert) as String)
    let literal: String = "@@ -1,2 +1,2 @@\n--- a/file\n+++ b/file\n " + marker
    h.assert_eq[String](
      "++ b/file\n" + marker,
      ApplyHunks("-- a/file\n" + marker, literal) as String)
    let long: String =
      "@@ -1,1025 +1,1025 @@\n" + "-a\n".mul(1025) + "+b\n".mul(1025)
    h.assert_eq[String](
      "b\n".mul(1025),
      ApplyHunks("a\n".mul(1025), long) as String)

    h.assert_eq[String](
      "a\nother",
      ApplyHunks.reverse("x\ny\nother", insert + next + drop) as String)
    h.assert_eq[String]("a\n", ApplyHunks.reverse("x", tail) as String)
    let first: String = "@@ -1 +1 @@\n+x\n-a\n" + marker
    h.assert_eq[String]("a", ApplyHunks.reverse("x\n", first) as String)
    h.assert_eq[String](
      "-- a/file\n" + marker,
      ApplyHunks.reverse("++ b/file\n" + marker, literal) as String)
    let pieces = [""; "\n"; "a\n"; "\r\n"; "a"; String.from_array([0; 255])]
    let bodies = Array[String]
    for p in pieces.values() do
      for q in pieces.values() do bodies.push(p + q) end
    end
    for (i, a) in bodies.pairs() do
      for (j, b) in bodies.pairs() do
        for n in [as USize: 0; 1; 3; USize.max_value()].values() do
          let patch = DiffLines.unified(a, b, n) as String
          let key: String = i.string() + "/" + j.string() + "/" + n.string()
          match \exhaustive\ ApplyHunks(a, patch)
          | let result: String => h.assert_eq[String](b, result, key)
          | InvalidData => h.fail(key)
          end
          match \exhaustive\ ApplyHunks.reverse(b, patch)
          | let original: String => h.assert_eq[String](a, original, key)
          | InvalidData => h.fail("reverse " + key)
          end
        end
      end
    end

class \nodoc\ iso _TestHunkErrors is UnitTest
  fun name(): String => "git/apply-hunks/errors"

  fun apply(h: TestHelper) ? =>
    let marker = "\\ No newline at end of file\n"
    let header = "@@ -1 +1 @@\n"
    let both: String = header + "-a\n+b\n"
    let insert = "@@ -0,0 +1 @@\n+x\n"
    let marked: String = insert + marker
    let base = "a\n"
    let errors: Array[String] =
      [ "--- a/file\n+++ b/file\n" + both
        "@@ -1 +1 @@ title\n-a\n+b\n"
        "@@ -1 +1 @@\r\n-a\n+b\n"
        "@@ -0 +1 @@\n-a\n+b\n"
        "@@ -1 +0 @@\n-a\n+b\n"
        "@@ -0,0 +0,0 @@\n"
        "@@ -0,0 +1 @@\n-a\n+x\n"
        "@@ -1 +0,0 @@\n+x\n-a\n"
        "@@ -1, +1 @@\n-a\n+b\n"
        "@@ -1 +1, @@\n-a\n+b\n"
        "@@ -2 +2 @@\n-a\n+b\n"
        "@@ -1 +2 @@\n-a\n+b\n"
        "@@ -1,2 +1 @@\n-a\n+b\n"
        "@@ -1 +1,2 @@\n-a\n+b\n"
        header; header + " a\n"; header + "!a\n+b\n"
        both + "+x\n"; both + "-a\n"; both + "junk\n"
        both + header; both + both; both + marker + marker
        header + "-a\n+b"; "@@ -1 +0,0 @@\n-a"; header + " a"
        both + marker.trim(0, marker.size() - 1)
        both + "\\ No newline at end of File\n"
        marker + both; header + "-a\n" + marker + "+b\n"
        header + "-a\n+\n" + marker
        marked; marked + "@@ -1,0 +3 @@\n+y\n"
        marked + "@@ -0,0 +2 @@\n+y\n"
        "@@ -1 +1,2 @@\n+x\n" + marker + " a\n"
        insert + header + "-a\n+b\n"
        insert + "@@ -1 +3 @@\n-a\n+b\n"
        header + "-aa\n+b\n"; header + "-a\r\n+b\n" ]
    for (i, patch) in errors.pairs() do
      h.assert_true(ApplyHunks(base, patch) is InvalidData, i.string())
    end
    let bad =
      [ ""; "-1"; "+1"; "01"; "x"; "100001"; "18446744073709551617"
        String.from_array([255]) ]
    for field in bad.values() do
      for i in Range[USize].till(0, 4) do
        let fields: Array[String] = ["1"; "1"; "1"; "1"]
        fields(i)? = field
        let patch: String =
          "@@ -" + fields(0)? + "," + fields(1)? + " +" + fields(2)? +
          "," + fields(3)? + " @@\n-a\n+b\n"
        h.assert_true(ApplyHunks(base, patch) is InvalidData)
      end
    end
    _exact(h)
    let extra = "@@ -1,2 +1 @@\n-a\n"
    let split: String = extra + marker + "-b\n+x\n"
    for malformed in
      [ split; header + "-a\n+x\n" + marker; "@@ -2 +1 @@\n-a\n+x\n"
        "@@ -1 +1,2 @@\n-a\n+x\n"; extra + "+x\n"; insert + "bad" ].values()
    do
      h.assert_true(ApplyHunks.reverse("x\n", malformed) is InvalidData)
    end
    h.assert_true(ApplyHunks.reverse("a\n", both) is InvalidData)
    h.assert_true(ApplyHunks.reverse("b", both) is InvalidData)
    let context = "@@ -1 +1,2 @@\n a\x00X\n+b\n"
    h.assert_true(ApplyHunks.reverse("a\x00Y\nb\n", context) is InvalidData)
    let restore: String = "@@ -1 +0,0 @@\n-a\n" + marker
    h.assert_true(ApplyHunks.reverse("more", restore) is InvalidData)

  fun _exact(h: TestHelper) =>
    let deletion = "@@ -1 +0,0 @@\n-a\n"
    let patch = "@@ -1,2 +1 @@\n a\x00X\n-b\n"
    let move = "@@ -1,0 +2 @@\n+x\n"
    h.assert_true(ApplyHunks("b\na\n", deletion) is InvalidData)
    h.assert_true(ApplyHunks("a\x00Y\nb\n", patch) is InvalidData)
    h.assert_true(ApplyHunks("a", deletion) is InvalidData)
    h.assert_true(ApplyHunks("a", move) is InvalidData)

class \nodoc\ iso _TestHunkLimits is UnitTest
  fun name(): String => "git/apply-hunks/limits"

  fun apply(h: TestHelper) ? =>
    let limit: USize = 16_777_216
    let bytes: String = "a".mul(limit)
    let lines: String = "\n".mul(100_000)
    let insert = "@@ -0,0 +1 @@\n+\n"
    let drop = "@@ -1 +0,0 @@\n-\n"
    for exact in [bytes; lines].values() do
      let over: String = "\n" + exact
      h.assert_true(ApplyHunks(over, "@@ -1 +0,0 @@\n-\n") is InvalidData)
      h.assert_eq[String](exact, ApplyHunks(exact, "") as String)
      h.assert_true(ApplyHunks(exact + "\n", "") is InvalidData)
      h.assert_true(ApplyHunks(exact, insert) is InvalidData)
      let shorter = exact.trim(1)
      let expected: String = "\n" + shorter
      h.assert_eq[String](expected, ApplyHunks(shorter, insert) as String)
      h.assert_true(ApplyHunks.reverse(over, insert) is InvalidData)
      h.assert_eq[String](exact, ApplyHunks.reverse(exact, "") as String)
      h.assert_true(ApplyHunks.reverse(exact, drop) is InvalidData)
      h.assert_eq[String](expected, ApplyHunks.reverse(shorter, drop) as String)
    end
    let all: String = "@@ -0,0 +1,100000 @@\n" + "+\n".mul(100_000)
    h.assert_eq[String](lines, ApplyHunks("", all) as String)
