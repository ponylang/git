# Release git

Before the first release, replace the unreleased installation instructions and status in the README. Agree on a version and verify the commit at the tip of `main`. From a fresh clone of `ponylang/git`, tag that commit and push the release tag. For example, to release 0.1.0, run these commands.

```sh
git tag release-0.1.0
git push origin release-0.1.0
```

The release workflow creates the version tag. Check the workflow results and the published documentation.
