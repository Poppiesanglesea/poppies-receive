#!/usr/bin/env python3
"""Synthetic browser check of Josh's reply box on waiting set-ups (17 Dec 2026). Real Chrome at iPhone size, the page from
this repo, every request answered here with made-up data. No network, no keys, no production data.
   python3 scripts/smoke-setup-reply.py [screenshot-dir]"""
import json, os, pathlib, sys
from playwright.sync_api import sync_playwright
html = (pathlib.Path(__file__).parent.parent / 'index.html').read_text()
shots = sys.argv[1] if len(sys.argv) > 1 else None
base = dict(id=7, status='needs_josh', note='Red sauerkraut may belong with the plain one.', price=None, receipt_id='r', input={'description': 'RED SAUERKRAUT 330g'},
            delivery_receipts=dict(supplier='Ceres Organics', department='Grocer'))
first = {**base, 'decision': dict(action='new_item', item_name='Ceres Organics - Red Sauerkraut', variation_name='Regular', confidence=.6, unit_cost_ex=2.84, doubt='tile')}
second = {**base, 'note': "I'll add it to the Sauerkraut tile.", 'price': dict(price=5.5, explain='Same markup as the 680g.'), 'input': {**base['input'], 'josh_note': 'Put it on the Sauerkraut tile as Red 330g'},
          'decision': dict(action='new_variation', item_name='Ceres Organics - Sauerkraut', variation_name='Red 330g', blank_sibling_name='680g', confidence=.95, unit_cost_ex=2.84)}
state, posts, errors = {'line': first}, [], []
def route(r):
    u, q = r.request.url, r.request
    head = {'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*'}
    if u.startswith('https://app.test/'): return r.fulfill(body=html, content_type='text/html')
    if 'supabase.co' not in u: return r.fulfill(body='', headers=head)
    if q.method == 'OPTIONS': return r.fulfill(body='', headers=head)
    body = {'owner': True, 'items': [], 'staff': [], 'cards': [], 'recent': [], 'months': []}
    if q.method == 'POST':
        posts.append((u.split('/functions/v1')[1], q.post_data))
        if '/reply' in u: state['line'] = second; body = {'ok': True}
        if '/owner/price' in u: body = {'result': {'status': 'created'}}
    elif u.endswith('/owner/needs'): body = [state['line']]
    elif '/owner/awaiting' in u: body = []
    r.fulfill(body=json.dumps(body), content_type='application/json', headers=head)
with sync_playwright() as p:
    exe = os.environ.get('CHROME_PATH')   # e.g. /opt/pw-browsers/chromium where Chrome isn't installed
    b = p.chromium.launch(executable_path=exe, args=['--no-sandbox']) if exe else p.chromium.launch(channel='chrome', args=['--no-sandbox'])
    pg = b.new_context(viewport={'width': 390, 'height': 844}, has_touch=True, is_mobile=True).new_page()
    pg.on('pageerror', lambda e: errors.append(str(e))); pg.route('**/*', route)
    pg.goto('https://app.test/'); pg.evaluate("OWNER='a'.repeat(48);KEY='b'.repeat(48);needsScreen('setup')")
    pg.get_by_text('Make a new tile').wait_for()
    if shots: pg.screenshot(path=f'{shots}/setup-reply-1.png', full_page=True)
    pg.fill('#n7', 'Put it on the Sauerkraut tile as Red 330g'); pg.tap('#nb7')
    pg.get_by_text('Add Red 330g to the existing tile').wait_for()
    assert pg.input_value('#p7') == '5.50', pg.input_value('#p7')
    assert pg.evaluate('document.documentElement.scrollWidth<=innerWidth'), 'sideways scroll'
    if shots: pg.screenshot(path=f'{shots}/setup-reply-2.png', full_page=True)
    pg.tap('#sp7'); pg.get_by_text('Created in Square.').wait_for(); assert pg.is_disabled('#sp7') and pg.is_disabled('#nb7')
    b.close()
assert not errors, errors
assert [x[0] for x in posts] == ['/owner-setup-reply/lines/7/reply', '/delivery-app/owner/price'], posts
print('OK', posts)
