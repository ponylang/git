use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) => PonyTest(env, this)

  fun tag tests(test: PonyTest) =>
    test(_TestSha1)
    test(_TestZlib)
    test(_TestPack)
    test(_TestDiscovery)
    test(_TestFetchAll)
    test(_TestPinRequest)
    test(_TestPinFinish)
    test(_TestUploadRejection)
    test(_TestShallowLimit)
    test(_TestBundle)
    test(_TestBundleHeader)
    test(_TestCreateBranch)
    test(_TestReplaceFiles)
    test(_TestPush)
    test(_TestHistory)
    test(_TestEdit)
    test(_TestReplay)
    test(_TestExport)
    test(_TestBudget)
