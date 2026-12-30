# Setup

This document specifies what `java-maven-setup` does beyond installing the JDK: how it installs a
pinned Maven, where it finds the Maven cache, how it resolves dependencies, and how it computes
its outputs. The logic is `scripts/java-maven-setup.sh`, one phase per bash step of `action.yml`.

Each normative statement carries a `<!-- claim: id -->` anchor, proven by the proofs in
`proofs/setup.prova.lua`. The proofs run the script with fake `mvn`, `java`, `wget`, `tar` and
`sudo` binaries on `PATH`, and a fake `./mvnw` where a proof needs a wrapper. The fakes record
every command and print what a real tool would, so nothing is downloaded or installed.

Two steps are delegated and not proven here: `actions/setup-java` installs the JDK named by
`java-version` and `java-distribution`, and `actions/cache` restores and saves the Maven cache.
The claims below cover how those steps are wired to the shell logic.

## The steps

<!-- claim: steps-wired -->
`action.yml` runs, in this order: `actions/setup-java`; the Maven install when `maven-version` is
set; the cache directory lookup (step id `maven-cache-dir`); `actions/cache` on that step's `dir`
output when `cache` is `true` (step id `maven-cache`); dependency resolution when
`install-dependencies` is `true`; then the Java version (step id `java-version-output`) and the
Maven version (step id `maven-version-output`). No bash step interpolates an input into its `run`
line; the Maven install reads `maven-version` from `INPUT_MAVEN_VERSION`.

## Installing Maven

<!-- claim: maven-installed -->
When `maven-version` is set to `V`, the action downloads
`https://archive.apache.org/dist/maven/maven-3/V/binaries/apache-maven-V-bin.tar.gz` with
`wget -q`, extracts it with `tar -xzf`, moves `apache-maven-V` to `/opt/maven` with `sudo mv`, and
adds `/opt/maven/bin` to `GITHUB_PATH`, so every later step finds that Maven first.

<!-- claim: maven-version-is-data -->
`maven-version` reaches the script as an environment variable and is used only as text in the URL
and file names. A version that contains spaces, quotes or `$(...)` is never run as shell code.

Before the logic moved into a script, `maven-version` was interpolated into the step, so a
`$(...)` in it ran on the runner.

## The Maven cache directory

<!-- claim: cache-dir-from-maven -->
When `mvn` is on `PATH`, the cache directory is what
`mvn help:evaluate -Dexpression=settings.localRepository -q -DforceStdout` prints: Maven's local
repository, including any `settings.xml` override. The step sets it as both its `dir` output (read
by the cache step) and the action's `maven-cache-dir` output.

<!-- claim: cache-dir-default -->
When `mvn` isn't on `PATH`, or that command fails, the cache directory is `$HOME/.m2/repository`.

## Dependencies

<!-- claim: dependencies-resolved -->
With a `pom.xml` in the working directory, the action runs `mvn dependency:resolve -B -q`. Without
one but with a `mvnw`, it runs `./mvnw dependency:resolve -B -q`. With neither, it logs
`No pom.xml or Maven wrapper found, skipping dependency installation` and succeeds. A failing
resolve fails the step.

## Outputs

<!-- claim: java-version-output -->
The `java-version` output is the text between the first pair of double quotes on the first line
of `java -version`, such as `21.0.5` from `openjdk version "21.0.5" 2024-10-15`.

<!-- claim: maven-version-output -->
The `maven-version` output is the third space-separated word of the first line of `mvn --version`,
such as `3.9.9` from `Apache Maven 3.9.9 (...)`. When `mvn` isn't on `PATH`, it is read the same
way from `./mvnw --version`; with neither, it is `not-installed`.
