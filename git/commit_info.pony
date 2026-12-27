class val CommitInfo
  """
  One commit. Parents follow the order in the commit, including duplicates.
  The author and committer fields contain the bytes after the header name
  and space, including any timestamp and offset. They exclude the newline.
  The message contains all bytes after the blank line. Treat these fields
  as untrusted data. The reader does not convert encodings or verify
  identities, dates or signatures.
  """
  let id: ObjectId
  let tree: ObjectId
  let parents: Array[ObjectId] val
  let author: String
  let committer: String
  let message: String

  new val _parse(commit: ObjectId, data: String) ? =>
    id = commit
    let input = _Cursor(data)
    tree = ObjectId.from_hex(_Info.field(input, "tree ")?)?
    let ids = recover iso Array[ObjectId] end
    while data.at("parent ", input.pos.isize()) do
      if ids.size() == _Commit.parent_limit() then error end
      ids.push(ObjectId.from_hex(_Info.field(input, "parent ")?)?)
    end
    parents = consume ids
    author = _Info.field(input, "author ")?
    committer = _Info.field(input, "committer ")?
    message = _Info.message(data, input.pos)?

  fun message_parts(): (String, String) =>
    """
    Return the subject and body as raw bytes. Skip leading blank lines.
    Join the lines of the first paragraph with one space. Remove trailing
    spaces, tabs and carriage returns from each of those lines. A line
    with only those bytes or no bytes is blank. LF ends a line.

    Skip blank lines after the subject. Keep all remaining bytes in the
    body. Preserve embedded NUL bytes in either part. A blank message
    gives two empty strings. Treat both strings as untrusted data.
    """
    let subject = recover iso String end
    var start: USize = 0
    var stop: USize = 0
    var pos: USize = 0
    var separated = false
    for b in message.values() do
      pos = pos + 1
      if (b != '\n') and (b != ' ') and (b != '\t') and (b != '\r') then
        if separated then return (consume subject, message.trim(start)) end
        stop = pos
      end
      if (b == '\n') or (pos == message.size()) then
        if stop > start then
          if subject.size() > 0 then subject.push(' ') end
          subject.append(message, start, stop - start)
        elseif subject.size() > 0 then
          separated = true
        end
        start = pos
      end
    end
    (consume subject, "")

  fun author_time(): (GitTime | InvalidData) =>
    """
    Read the date after the first '>' in the author header. Expect one
    space, unsigned decimal U64 seconds without padding, one space and
    a signed HHMM offset from 00:00 to 23:59 in either direction.
    Return InvalidData for any other suffix. Ignore the identity.
    """
    try GitTime._parse(author)? else InvalidData end

  fun committer_time(): (GitTime | InvalidData) =>
    """
    Read the committer date using the same rules as author_time.
    The two dates can differ. Neither date proves when a change occurred.
    """
    try GitTime._parse(committer)? else InvalidData end

primitive _Info
  fun apply(objects: (_Objects | _IndexedStore), id: ObjectId, peel: Bool)
    : (CommitInfo | GitError)
  =>
    match \exhaustive\ _Read.commit_target(id, objects, peel)
    | (let commit: ObjectId, _) =>
      try
        match \exhaustive\ _Read._get(objects, commit._raw()?)
        | let obj: _Object => CommitInfo._parse(commit, obj.body)?
        | let err: GitError => err
        end
      else
        InvalidData
      end
    | let err: GitError => err
    end

  fun field(input: _Cursor, key: String): String ? =>
    if input.take(key.size())? != key then error end
    let data = input.data
    let start = input.pos
    let stop = data.find("\n", start.isize())?.usize()
    if stop == start then error end
    input.pos = stop + 1
    data.trim(start, stop)

  fun message(data: String, start: USize): String ? =>
    var pos = start
    while data(pos)? != '\n' do
      let stop = data.find("\n", pos.isize())?.usize()
      // A continuation belongs to the preceding optional header.
      if data(pos)? == ' ' then
        if pos == start then error end
      else
        let offset = pos.isize()
        if (data.find(" ", offset)?.usize() >= stop) or
          data.at("tree ", offset) or data.at("parent ", offset) or
          data.at("author ", offset) or data.at("committer ", offset)
        then
          error
        end
      end
      pos = stop + 1
    end
    if data.trim(0, pos).contains("\x00") then error end
    data.trim(pos + 1)
