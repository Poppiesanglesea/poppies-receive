"""Offline UI smoke test. Requires Python Playwright and Chromium. Run from repo root."""
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo
from urllib.parse import urlsplit
from shutil import which
from playwright.sync_api import sync_playwright

def check(browser, width, owner):
    page = browser.new_page(viewport=dict(width=width, height=844), timezone_id="Australia/Melbourne")
    page.set_default_timeout(2800)
    errors, writes = [], []
    page.on("pageerror", lambda e: (print(e),errors.append(str(e))))
    now = datetime.now(ZoneInfo("Australia/Melbourne"))
    note = dict(id=1, department="Grocer", kind="use_soon", item="Yoghurt", use_by=str(now.date()+timedelta(days=1)), created_by="Sam", created_at=now.isoformat())
    notes = dict(open=[note], staff=["Sam"], done_today=[], owner=owner)
    task = dict(id=7, kind="count", status="open", info=dict(description="Carrots", unit="Box", qty=2, unit_price=12),
                candidates=[dict(stock_item_id=2,name="Carrots",count_unit="each")])
    deliveries = dict(owner=owner, staff=["Sam"], cards=[dict(source_id="abc",supplier="Fresh Co",tasks=[task],invoice_date="2026-12-14")])
    data = {"/notes":notes,"/calendar":dict(notes=[],use_by=[]),"/deliveries":deliveries,
            "/shift":dict(labels_ready=[],counts_done=[],tags_done_today=2),"/retail-lines":dict(cards=[]),
            "/owner/grocer-inbox":dict(items=[]),"/order-items/search":[dict(name="Carrots",supplier="Fresh Co",stock_item_id=2)],
            "/recent-deliveries":dict(recent=[dict(id=str(i),kind="invoice",date="2026-12-14") for i in range(5)])}
    def handler(route):
        req=route.request
        if req.url=="https://app.test/":
            return route.fulfill(path="index.html",content_type="text/html")
        if req.url=="https://app.test/icons/icon-192.png":
            return route.fulfill(path="icons/icon-192.png")
        if "/functions/v1/" not in req.url:
            return route.abort()
        path=urlsplit(req.url).path.split("/delivery-app")[-1]
        if req.method=="POST":
            writes.append(path)
            assert path=="/notes"
            n=req.post_data_json
            notes["open"].append(dict(n,id=len(notes["open"])+1,created_by=n["by"],created_at=now.isoformat()))
            return route.fulfill(json=dict(ok=True))
        if path.startswith("/recent-deliveries/"):
            if path.endswith("/2"):
                return route.abort()
            line=dict(status="booked",stock_item_id=2,qty=3,unit="kg",unit_price_ex_gst=22)
            return route.fulfill(json=dict(source_id=path.split("/")[-1],owner=True,supplier="Farm",lines=[line]))
        return route.fulfill(json=data.get(path,{}))
    page.route("**/*",handler)
    page.add_init_script("localStorage.pd_key='synthetic';"+("localStorage.pd_owner='test';" if owner else ""))
    page.goto("https://app.test/")
    def click(label):
        page.get_by_text(label,exact=True).click()
    def fits():
        assert not errors, errors
        assert page.evaluate("document.body.scrollWidth <= innerWidth"), page.locator('h2').first.inner_text()
    page.wait_for_selector("progress")
    assert page.locator("progress").get_attribute("max")=="3"
    fits()
    page.screenshot(path=f"/tmp/shift-{width}.png")
    page.locator("#dlv .big").click()
    page.locator(".guide-next").click()
    page.check('input[name=c7][value="2"]')
    page.fill("#n7","11")
    click("Done for now")
    click("Resume · Fresh Co")
    assert page.input_value("#n7")=="11"
    task["status"]="done"
    task["answer"]=dict(count=11)
    click("Done for now")
    page.wait_for_function("document.querySelector('progress')?.max===2")
    assert "Resume" not in page.inner_text("#work-summary")
    click("Record markdown check")
    page.fill("#nf-body","Two left, check with Josh")
    page.evaluate("Promise.all([noteSave(0),noteSave(0)])")
    page.get_by_text("Review recorded by",exact=False).first.wait_for()
    assert len(writes)==1 and notes["open"][0]==note
    click("Ask Josh")
    page.fill("#nf-body","Which label should I print?")
    click("Sam")
    page.get_by_text("Ask Josh: Which label should I print?",exact=True).wait_for()
    fits()
    if owner:
        page.click("#tab-josh")
        page.wait_for_selector(".question")
        fits()
        page.click(".question")
        page.wait_for_selector("#note3")
    else:
        assert not page.is_visible("#tab-josh")
    page.click("#tab-find")
    page.click("#fc-history")
    page.evaluate("scanBarcode=cb=>cb('12345678');scanHistory()")
    page.locator("#history-list .big").click()
    click("Check older invoices")
    page.wait_for_function("document.querySelector('#history-more')?.innerText.includes('5 of 5')")
    assert "1 unavailable" in page.inner_text("#history-more")
    assert page.locator("#history-rows .card").count()==4
    assert ("$22" in page.inner_text("#history-rows"))==owner
    fits()
    assert writes==["/notes","/notes"]
    print(width,"owner" if owner else "staff","passed")
    page.close()

if __name__=="__main__":
    with sync_playwright() as p:
        browser=p.chromium.launch(executable_path=which("chromium"))
        for width,owner in [(390,True),(768,False),(320,False)]:
            check(browser,width,owner)
        browser.close()
