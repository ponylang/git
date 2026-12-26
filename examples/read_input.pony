use "files"

primitive ReadInput
  """
  Read a stable input file for the command-line examples.
  """
  fun apply(env: Env, name: String, limit: USize = USize.max_value())
    : String ?
  =>
    """
    Return the file bytes. Fail on a read error, a short read or a
    size above the limit.
    """
    let file = OpenFile(FilePath(FileAuth(env.root), name)) as File
    let size = file.size()
    // read_string(0) can set FileEOF for an empty file.
    let data: String =
      if (size == 0) or (size > limit) then "" else file.read_string(size) end
    file.dispose()
    if (file.errno() isnt FileOK) or (data.size() != size) then error end
    data

  fun bundle(env: Env): String ? =>
    """
    Read repo.bundle with room for an 8 MiB header and a 64 MiB pack.
    """
    apply(env, "repo.bundle", 75_497_472)?

  fun pack(env: Env): String ? =>
    """
    Read objects.pack with the 64 MiB pack limit.
    """
    apply(env, "objects.pack", 67_108_864)?
