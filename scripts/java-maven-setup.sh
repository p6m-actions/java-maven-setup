#!/usr/bin/env bash
# The logic of p6m-actions/java-maven-setup, one phase per invocation:
#
#   java-maven-setup.sh maven | cache-dir | dependencies | java-version | maven-version
#
# action.yml runs each phase as its own step. The one input the shell logic reads arrives as an
# environment variable, never interpolated into the script:
#
#   INPUT_MAVEN_VERSION   the Maven version the maven phase installs
#
# Outputs go to $GITHUB_OUTPUT, and the maven phase adds Maven to $GITHUB_PATH. GitHub runs a
# `shell: bash` step with `bash -e -o pipefail`; the script sets the same, so every command behaves
# as it did inline. The specification is docs/design/setup.md.
set -eo pipefail

output="${GITHUB_OUTPUT:-/dev/null}"
phase="${1:-}"

case "$phase" in
  maven)
    maven_version="${INPUT_MAVEN_VERSION:-}"
    wget -q "https://archive.apache.org/dist/maven/maven-3/${maven_version}/binaries/apache-maven-${maven_version}-bin.tar.gz"
    tar -xzf "apache-maven-${maven_version}-bin.tar.gz"
    sudo mv "apache-maven-${maven_version}" /opt/maven
    echo "/opt/maven/bin" >> "${GITHUB_PATH:-/dev/null}"
    ;;

  cache-dir)
    if command -v mvn &> /dev/null; then
      MAVEN_CACHE_DIR=$(mvn help:evaluate -Dexpression=settings.localRepository -q -DforceStdout 2>/dev/null || echo "$HOME/.m2/repository")
    else
      MAVEN_CACHE_DIR="$HOME/.m2/repository"
    fi
    echo "dir=$MAVEN_CACHE_DIR" >> "$output"
    echo "maven-cache-dir=$MAVEN_CACHE_DIR" >> "$output"
    ;;

  dependencies)
    if [ -f "pom.xml" ]; then
      mvn dependency:resolve -B -q
    elif [ -f "mvnw" ]; then
      ./mvnw dependency:resolve -B -q
    else
      echo "No pom.xml or Maven wrapper found, skipping dependency installation"
    fi
    ;;

  java-version)
    JAVA_VERSION=$(java -version 2>&1 | head -n 1 | cut -d'"' -f2)
    echo "java-version=$JAVA_VERSION" >> "$output"
    ;;

  maven-version)
    if command -v mvn &> /dev/null; then
      MAVEN_VERSION=$(mvn --version 2>/dev/null | head -n 1 | cut -d' ' -f3)
    elif [ -f "mvnw" ]; then
      MAVEN_VERSION=$(./mvnw --version 2>/dev/null | head -n 1 | cut -d' ' -f3)
    else
      MAVEN_VERSION="not-installed"
    fi
    echo "maven-version=$MAVEN_VERSION" >> "$output"
    ;;

  *)
    echo "usage: java-maven-setup.sh maven|cache-dir|dependencies|java-version|maven-version" >&2
    exit 2
    ;;
esac
