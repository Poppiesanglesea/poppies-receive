#!/usr/bin/env python3
# Builds the live rolled-back check: the migration (without its begin/commit) inside the template. Prints to stdout.
import pathlib, re
here = pathlib.Path(__file__).resolve().parent
mig = (here.parent / "migrations/20270113_app_error_log.sql").read_text()
mig = re.sub(r"(?m)^begin;\n", "", mig, count=1)
mig = re.sub(r"(?m)^commit;\n?", "", mig, count=1)
mig = mig.replace("on commit drop as select sort, check_name", "as select sort, check_name")
rb = (here.parent / "rollback/20270113_app_error_log_rollback.sql").read_text()
rb = re.sub(r"(?m)^begin;\n", "", rb, count=1)
rb = re.sub(r"(?m)^commit;\n?", "", rb, count=1)
print((here / "app_error_log_live_rollback_test.tmpl.sql").read_text().replace("-- @@MIGRATION@@", mig).replace("-- @@ROLLBACK@@", rb))
