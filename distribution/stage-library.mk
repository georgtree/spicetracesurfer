# Include after the package Makefile. TclCSV may install its DLL one level
# below pkgIndex.tcl. Keep the relative path used by the native loader.
.PHONY: stage-library
stage-library:
	@test "$(SHARED_BUILD)" = 1
	@set -e; cd "$(pkglibdir)"; \
	  found=; \
	  for path in "$(PKG_LIB_FILE)" */"$(PKG_LIB_FILE)"; do \
	    test -f "$$path" && test -s "$$path" || continue; \
	    if test -n "$$found"; then \
	      echo "Multiple copies of $(PKG_LIB_FILE) in $(pkglibdir)" >&2; exit 1; \
	    fi; \
	    found=$$path; \
	  done; \
	  if test -z "$$found"; then \
	    echo "Missing $(PKG_LIB_FILE) in $(pkglibdir) or a platform subdirectory" >&2; exit 1; \
	  fi; \
	  printf '%s %s %s\n' "$(PACKAGE_NAME)" "$(PACKAGE_VERSION)" "$$found" > "$(CURDIR)/stage-library.txt"
