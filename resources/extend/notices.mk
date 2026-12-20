# Every package carries the suite's NOTICE and the license of xml2lua, which the
# template vendors without one. Each driver's driver.c4zproj already packs www/.
.PHONY: package-notices
package: package-notices
package-notices:
	@for driver_dir in build/oss/drivers/*/; do \
		cp NOTICE "$${driver_dir}www/NOTICE.txt" && \
		cp vendor/xml/LICENSE "$${driver_dir}www/License-xml2lua.txt" || exit 1; \
	done
