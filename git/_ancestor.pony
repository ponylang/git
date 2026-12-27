primitive _Ancestor
  fun parse(suffix: String): (Array[USize] val | InvalidRequest) =>
    if (suffix.size() == 0) or (suffix.size() > 4096) then
      return InvalidRequest
    end
    let steps = recover iso Array[USize] end
    try
      var pos: USize = 0
      while pos < suffix.size() do
        let op = suffix(pos)?
        if (op != '^') and (op != '~') then return InvalidRequest end
        pos = pos + 1
        let start = pos
        var n: USize = 0
        while pos < suffix.size() do
          let digit = suffix(pos)?
          if (digit < '0') or (digit > '9') then break end
          n = (n * 10) + (digit - '0').usize()
          if n > 100_000 then return InvalidRequest end
          pos = pos + 1
        end
        if start == pos then n = 1 end
        if n == 0 then continue end
        if op == '^' then
          if steps.size() == 1_000 then return InvalidRequest end
          steps.push(n - 1)
        else
          if n > (1_000 - steps.size()) then return InvalidRequest end
          while n > 0 do
            steps.push(0)
            n = n - 1
          end
        end
      end
      consume steps
    else
      InvalidRequest
    end

  fun apply(
    store: (_Objects | _IndexedStore),
    start: ObjectId,
    peel: Bool,
    steps: Array[USize] val,
    links: USize = 500_000)
    : (ObjectId | None | GitError)
  =>
    var id = start
    var remaining = links
    var pos: USize = 0
    while pos <= steps.size() do
      match \exhaustive\ _Info(store, id, peel and (pos == 0))
      | let info: CommitInfo =>
        if info.parents.size() > remaining then return InvalidData end
        remaining = remaining - info.parents.size()
        if pos == steps.size() then return info.id end
        try id = info.parents(steps(pos)?)? else return None end
        pos = pos + 1
      | let err: GitError => return err
      end
    end
    InvalidData
