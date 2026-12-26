# Include this from Makefile.local to list one driver: the one that carries the others. The ZIP and the release then
# leave out the drivers it carries, which are kept in dist/<build>/carried for the project's own checks.
# Release extend.updates from v0.0.20 or later first: an earlier updater refuses a release without every driver's file.
.PHONY: carried
zip: carried
carried:
	@for build in $(DISTRIBUTIONS); do \
		rm -rf "dist/$$build/carried" && mkdir -p "dist/$$build/carried" || exit 1; \
		for copy in build/$$build/drivers/*/c4z/*.c4z; do \
			[ -e "$$copy" ] || continue; \
			cp "$$copy" "dist/$$build/carried/" && rm -f "dist/$$build/c4z/$$(basename "$$copy")" || exit 1; \
		done; \
	done
