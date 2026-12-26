use "pony_test"
use "net"
use "collections"

actor \nodoc\ Main is TestList
  new create(env: Env) => PonyTest(env, this)

  fun tag tests(test: PonyTest) =>
    test(_TestEndpoint)

class \nodoc\ iso _TestEndpoint is UnitTest
  fun name(): String => "https/endpoint"

  fun apply(h: TestHelper) ? =>
    let dns: String =
      recover val String.from_array(Array[U8].init(97, 63)) end
    _Endpoint("a." + dns, "/a/_~-.git", 65535)?
    _Endpoint("a", "/b", 1)?
    let path': String =
      "/" + recover val String.from_array(Array[U8].init(97, 4095)) end
    _Endpoint("a", path', 1)?
    _invalid(h, "a", path' + "b")
    let auth = TCPConnectAuth(h.env.root)
    Server(auth, "a", "/b" where idle_ms = 1)?
    Server(auth, "a", "/b" where idle_ms = 18_446_744_073_709)?
    for timeout in [as U64: 0; 18_446_744_073_710].values() do
      try
        Server(auth, "a", "/b" where idle_ms = timeout)?
        h.fail("Accepted invalid idle timeout")
      end
    end
    for host in
      [ as String: ""; "."; "a."; ".a"; "a..a"; "a-"; "-b"; dns + "a"
        dns + "." + dns + "." + dns + "." + dns].values()
    do
      _invalid(h, host, "/ok")
    end
    for path in [""; "/"; "/a/"; "/a//b"; "/."; "/a/.."; "a"].values() do
      _invalid(h, "example.org", path)
    end
    _invalid(h, "example.org", "/a", 0)
    let chars =
      "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"
    for i in Range[USize].till(0, 256) do
      let c: String = String.from_array([i.u8()])
      if not chars.contains(c) and (c != ".") then
        _invalid(h, "a" + c + "b", "/ok")
        if (c != "_") and (c != "~") and (c != "/") then
          _invalid(h, "a", "/a" + c + "b")
        end
      end
      if (i < 32) or (i == 127) then
        _bad_auth(h, c, "pass")
        _bad_auth(h, "user", c)
      end
    end
    _bad_auth(h, "name:extra", "pass")
    Basic("name", "a:b")?

  fun _invalid(h: TestHelper, host: String, path: String, port: U16 = 443) =>
    try
      _Endpoint(host, path, port)?
      h.fail("Accepted an invalid host, port or path")
    end

  fun _bad_auth(h: TestHelper, user: String, password: String) =>
    try
      Basic(user, password)?
      h.fail("Accepted invalid credentials")
    end
