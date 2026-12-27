use "files"
use "pony_test"

class \nodoc\ iso _TestReadHead is UnitTest
  fun name(): String => "git/read-head"

  fun apply(h: TestHelper) ? =>
    let auth = FileAuth(h.env.root)
    let temp = FilePath.mkdtemp(auth, "tmp.git.")?
    try
      let invalid = FilePath(auth, temp.path + "\x00bad")
      h.assert_true(OpenRepository.head(invalid) is InvalidRequest)
      h.assert_true(OpenRepository.head(temp) is InvalidData)
      let caps =
        recover val
          FileCaps .> set(FileRead) .> set(FileStat) .> set(FileLookup)
        end
      let dir = FilePath(auth, temp.path, caps)
      let path = temp.join("HEAD")?
      let name': String = "refs/" + String.from_array(Array[U8].init('x', 1019))
      let hex: String = "a" + _Names.zero().trim(1)
      for suffix in [""; "\n"].values() do
        _IndexFixture.write(temp, "HEAD", "ref: " + name' + suffix)?
        h.assert_eq[String](name', OpenRepository.head(dir) as String)
        h.assert_true(path.remove())
        _IndexFixture.write(temp, "HEAD", hex + suffix)?
        h.assert_eq[String](hex, (OpenRepository.head(dir) as ObjectId).hex)
        h.assert_true(path.remove())
      end
      for bad in
        [ as String: ""; "ref: HEAD"; "ref:refs/heads/main"; "ref: refs/x.lock"
          "ref:\trefs/heads/main"; "ref: refs/heads/main\n\n"
          "ref: " + name' + "x"; "ref: " + name' + "x\n"; _Names.zero()
          hex.upper(); hex + "\n\n"; "ref: refs/tags/../bad" ].values()
      do
        _IndexFixture.write(temp, "HEAD", bad)?
        h.assert_true(OpenRepository.head(dir) is InvalidData)
        h.assert_true(path.remove())
      end
      _IndexFixture.write(temp, "HEAD", "ref: refs/heads/main\n")?
      for missing in [FileRead; FileStat; FileLookup].values() do
        let rights = recover val FileCaps .> all() .> unset(missing) end
        let denied = FilePath(auth, temp.path, rights)
        h.assert_true(OpenRepository.head(denied) is ReadFailed)
      end
    else
      error
    then
      h.assert_true(temp.remove())
    end
