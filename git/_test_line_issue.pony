use "collections"
use "pony_test"

class \nodoc\ iso _TestLineIssue is UnitTest
  fun name(): String => "git/diff-lines/check"

  fun apply(h: TestHelper) ? =>
    let mixed = " \tname \n<<<<<<< ours\r\n=======\n||||||| base\n>>>>>>> t"
    let issues = DiffLines.check("", mixed) as Array[LineIssue] val
    h.assert_eq[USize](5, issues.size())
    _issue(h, issues(0)?, 0, "ti")
    _issue(h, issues(1)?, 1, "tm")
    for i in Range[USize].till(2, 5) do _issue(h, issues(i)?, i, "m") end
    let clean = DiffLines.check(mixed, mixed) as Array[LineIssue] val
    h.assert_eq[USize](0, clean.size())
    _none(h, "", "<<<<<<<\tname\n>>>>>>>")?
    let no = " <<<<<<< x\n<<<<<<<\n>>>>>>>\tname\n========\n|||||||x\n"
    let more = "======x \tend\n<<<<<x< name\n\t  text\n\ttext \there"
    _none(h, "", no + more)?
    _none(h, "bad \n=======\n", "")?
    _none(h, "a\n\n\n", "a\n\n")?
    _none(h, "x\n\n", "y\n\n")?
    _one(h, "x\n \n", "x\n \n\n", 1, "b")?
    _none(h, "\n\n", "\n\n")?
    _one(h, "x\n \ny\n", "x\n \n", 1, "b")?
    _one(h, "x\n", "x\n \t\r\n", 1, "tb")?
    _one(h, "", "\n\n", 0, "b")?
    _one(h, "", "x\n ", 1, "tb")?
    _one(h, "", "a\x00b\t", 0, "t")?
    _one(h, "", "|||||||\tbase", 0, "m")?
    _one(h, "", "=======\r\n", 0, "tm")?
    _one(h, "", "tab\t\r\n", 0, "t")?
    _one(h, "", "\t \t" + String.from_array([255]), 0, "i")?
    _one(h, "", " \ta\nend", 0, "i")?
    let a = "old\nsame \nremoved\nkept\nend\n"
    let b = "x \nsame \nkept\n \ty\nend\n"
    let changes = DiffLines.check(a, b) as Array[LineIssue] val
    h.assert_eq[USize](2, changes.size())
    _issue(h, changes(0)?, 0, "t")
    _issue(h, changes(1)?, 3, "i")
    _generated(h)?
    let exact: String = "\n".mul(100_000)
    _one(h, "", exact, 0, "b")?
    h.assert_true(DiffLines.check("", exact + "\n") is InvalidData)
    let old: String = "a\n".mul(1_025)
    let fresh: String = "b\n".mul(1_025)
    h.assert_true(DiffLines.check(old, fresh) is InvalidData)

  fun _generated(h: TestHelper) ? =>
    for n in Range[USize].till(0, 32) do
      let prefix = "prefix\n".mul(n)
      let base: String = prefix + "end\n"
      for (row, flags) in
        [ ("a ", "t"); (" \tx", "i"); ("======= ", "tm"); (" \tx\t", "ti")
          (">>>>>>> next", "m"); (" \t", "t") ].values()
      do
        let fresh: String = prefix + row + "\nend\n"
        _one(h, base, fresh, n, flags)?
        _none(h, fresh, base)?
      end
    end

  fun _none(h: TestHelper, a: String, b: String) ? =>
    let issues = DiffLines.check(a, b) as Array[LineIssue] val
    h.assert_eq[USize](0, issues.size())

  fun _one(h: TestHelper, a: String, b: String, pos: USize, flags: String) ? =>
    let issues = DiffLines.check(a, b) as Array[LineIssue] val
    h.assert_eq[USize](1, issues.size())
    _issue(h, issues(0)?, pos, flags)

  fun _issue(h: TestHelper, item: LineIssue, index: USize, flags: String) =>
    h.assert_eq[USize](index, item.offset)
    h.assert_eq[Bool](flags.contains("t"), item.trailing_whitespace)
    h.assert_eq[Bool](flags.contains("i"), item.space_before_tab)
    h.assert_eq[Bool](flags.contains("m"), item.conflict_marker)
    h.assert_eq[Bool](flags.contains("b"), item.new_blank_at_end)
