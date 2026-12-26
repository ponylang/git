use "pony_test"

class \nodoc\ iso _TestSha1 is UnitTest
  fun name(): String => "sha1/padding"

  fun apply(h: TestHelper) ? =>
    for n in [as USize: 0; 47; 48; 55; 56; 57; 120; 129].values() do
      let data: String = recover val String.from_array(Array[U8].init(1, n)) end
      let prefix = "prefix: "
      h.assert_eq[String](_Sha1(prefix + data)?, _Sha1(data, prefix)?)
    end
    h.assert_eq[String](
      "da39a3ee5e6b4b0d3255bfef95601890afd80709",
      _Hex(_Sha1(recover val String.from_array(Array[U8].init(97, 0)) end)?))
    h.assert_eq[String](
      "c1c8bbdc22796e28c0e15163d20899b65621d65a",
      _Hex(_Sha1(recover val String.from_array(Array[U8].init(97, 55)) end)?))
    h.assert_eq[String](
      "c2db330f6083854c99d4b5bfb6e8f29f201be699",
      _Hex(_Sha1(recover val String.from_array(Array[U8].init(97, 56)) end)?))
    h.assert_eq[String](
      "03f09f5b158a7a8cdad920bddc29b81c18a551f5",
      _Hex(_Sha1(recover val String.from_array(Array[U8].init(97, 63)) end)?))
    h.assert_eq[String](
      "0098ba824b5c16427bd7a1122a5a442a25ec644d",
      _Hex(_Sha1(recover val String.from_array(Array[U8].init(97, 64)) end)?))
    h.assert_eq[String](
      "11655326c708d70319be2610e8a57d9a5b959d3b",
      _Hex(_Sha1(recover val String.from_array(Array[U8].init(97, 65)) end)?))
