#!/usr/bin/env python3
"""Builds the runnable live rolled-back test of 20270110 (see setup_reply_live_rollback_test.tmpl.sql).
   python3 db/tests/build_setup_reply_test.py > /tmp/setup_reply_test.sql"""
import json, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
t = (root / 'tests/setup_reply_live_rollback_test.tmpl.sql').read_text()
real = json.loads((root / 'tests/local/square_licorice_strap_20261217.json').read_text())
for k, f in [('__MIGRATION_0110__', 'migrations/20270110_setup_reply.sql'), ('__ROLLBACK_0110__', 'rollback/20270110_setup_reply_rollback.sql'),
             ('__ROLLBACK_0109__', 'rollback/20270109_new_stock_brand_tiles_rollback.sql'), ('__MIGRATION_0109__', 'migrations/20270109_new_stock_brand_tiles.sql')]:
    s = (root / f).read_text()
    for tag in ('$mig$', '$rb$', '$rb9$', '$m9$', '$t$', '$o$'): assert tag not in s, (f, tag)
    t = t.replace(k, s)
t = t.replace('__REAL_OBJECT__', json.dumps(real))
print(t)
