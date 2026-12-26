primitive ReleaseVersion
  """
  The release examples reserve filenames with three numeric components.
  """
  fun apply(stem: String): Bool =>
    """
    Check for three groups of ASCII digits separated by dots.
    """
    var dots: USize = 0
    var digit = false
    for ch in stem.values() do
      if (ch >= '0') and (ch <= '9') then
        digit = true
      elseif (ch == '.') and digit then
        dots = dots + 1
        digit = false
      else
        return false
      end
    end
    (dots == 2) and digit
