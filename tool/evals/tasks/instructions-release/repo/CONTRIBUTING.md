# Releasing

1. Bump "version" in package.json.
2. Add a section to the TOP of CHANGELOG.md (below the "# Changelog" title) named "## <version>" with "### Added" and/or "### Fixed" subsections, one "- " bullet per change.
3. Write the version to the VERSION file (just the number, followed by a newline).
4. Commit everything in ONE commit whose message starts with "release: v<version>".
5. Never edit LICENSE.
