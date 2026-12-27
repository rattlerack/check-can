# check-can

A GitHub action that checks a project in [Rattle](https://rattlerack.com) on each push to its default branch and in each pull request. It installs
rack and the toolchain that the project's `rack.lock` names, checks every proof and runs the tests. What fails is shown at its line.

## Use it

Run `rack lock` in the project and commit `rack.lock`. Then add `.github/workflows/check.yml`:

```yaml
on:
  push:
    branches: [main]
  pull_request:
  schedule:
    - cron: '23 5 * * 1'
permissions:
  contents: read
jobs:
  check:
    runs-on: ubuntu-24.04
    timeout-minutes: 90
    steps:
      - uses: actions/checkout@v7
      - uses: rattlerack/check-can@v0.3.59
```

For `main`, put the name of the repository's default branch. Any other branch is checked once it has a pull request.

`runs-on: ubuntu-24.04` is the one machine that is supported, in a public repository and in no container: GitHub's machines for private
repositories have less memory than a build needs. A release never changes, so its tag always means the same action.

| Input | Default | |
|---|---|---|
| `folder` | `.` | The project's folder in the repository. |
| `for-registry` | `true` | Whether a library is meant for [the registry of cans](https://rattlerack.com/docs/how-to/publish-a-can). It then also has to have what [the registry asks](https://rattlerack.com/docs/reference/registry#the-publication-policy), such as a licence, a description and a homepage. Set it to `false` for a library that you will not submit. It changes nothing for a program. |

A library is checked by `rack can prepare`. A program is checked by `rack verify` and `rack test`, and so are a library with
`for-registry: false` and a whole workspace, when `folder` is its top.

## What it shows

- Up to ten failures at their lines, which is as many as GitHub shows of one step: a goal that is not proved, a contract or code that the
  compiler refuses, a test that fails.
- In the run's summary, what rack reported, and the rack and the toolchain that checked. It says so when `rack.lock` selects another
  toolchain than the default branch's does.

## What changes between runs

- **The toolchain** is the one in `rack.lock`, and changes only with it.
- **rack** is always the newest. A new rack can refuse what an older one took, so a project can fail without a change of yours. The weekly
  run above finds that when you do not push.
- **Kept between runs** is the toolchain's archive and nothing else. A push to the default branch saves it, before any code of the project
  runs, and rack holds it against the registry's signed catalog each time it installs from it. No proof result is kept: each run checks the
  project's proofs itself.

## A pull request from a stranger

Its code is compiled and its tests run in rack's sandbox, without network and without your files. With the event `pull_request`, GitHub gives
it a token that can only read, no secrets, and no way to change what other runs take from the cache. It can change the workflow and
`rack.lock` too, so look at both before you merge.

Do not use `pull_request_target` in place of `pull_request`: it runs with your repository's rights.

## What it does not do

- It submits and publishes nothing, and needs no secret.
- It does not say that a contract asks enough, or that code is safe: [Trust and proofs](https://rattlerack.com/docs/explanation/trust-and-proofs)
  says what a checked proof means.

## Licence

Apache-2.0: see [LICENSE](LICENSE). Rattle is experimental research software.

RattleRack is independent, community-operated tooling, not affiliated with or endorsed by Rattle's authors. It is not an Anthropic product.
