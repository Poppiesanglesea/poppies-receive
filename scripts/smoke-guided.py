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
    task["age_days"]=4
    tag=dict(id=8,kind="tag",status="open",age_days=2,parts=[],price_mode="apply_on_confirm",info=dict(name="Large organic blueberries 250g",old=14.50,new=15.00))
    deliveries = dict(owner=owner, staff=["Sam"], cards=[dict(source_id="abc",supplier="Fresh Co",tasks=[task,tag],invoice_date="2026-12-14")])
    data = {"/notes":notes,"/calendar":dict(notes=[],use_by=[]),"/deliveries":deliveries,
            "/shift":dict(labels_ready=[],counts_done=[],tags_done_today=2),"/retail-lines":dict(cards=[]),
            "/owner/grocer-inbox":dict(items=[]),"/order-items/search":[dict(name="Carrots",supplier="Fresh Co",stock_item_id=2)],
            "/recent-deliveries":dict(recent=[dict(id=str(i),kind="invoice",date="2026-12-14") for i in range(5)])}
    data["/owner/aged-jobs"]=dict(total=1,jobs=[dict(task,source_id="abc",supplier="Fresh Co",name="Carrots")])
    reads=[]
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
            if path=="/notes/1/check":
                n=req.post_data_json
                assert set(n)=={"by","body","op_id"}
                note["checked_today"]=dict(by=n["by"],at=now.isoformat(),text=n["body"])
                return route.fulfill(json=dict(ok=True,note=note))
            assert path=="/notes"
            n=req.post_data_json
            notes["open"].append(dict(n,id=len(notes["open"])+1,created_by=n["by"],created_at=now.isoformat()))
            return route.fulfill(json=dict(ok=True))
        reads.append(path)
        if path=="/product-history/2":
            line=dict(supplier="Farm",qty=3,unit="kg",unit_price_ex_gst=22)
            return route.fulfill(json=dict(owner=True,stock_item_id=2,deliveries=[line],shelf_changes=[],open_jobs=0))
        return route.fulfill(json=data.get(path,{}))
    page.route("**/*",handler)
    page.add_init_script("localStorage.pd_key='synthetic';"+("localStorage.pd_owner='test';" if owner else ""))
    page.goto("https://app.test/")
    def click(label):
        page.get_by_text(label,exact=True).click()
    def fits():
        assert not errors, errors
        assert page.evaluate("document.body.scrollWidth <= innerWidth"), page.locator('h2').first.inner_text()
    page.wait_for_selector("#dlv-bar small")
    assert "2 carried over" in page.inner_text("#dlv-bar")
    fits()
    page.screenshot(path=f"/tmp/shift-{width}.png")
    page.locator("#dlv .big").click()
    page.locator(".guide-next").click()
    fits()
    btn=page.locator(".tag-table button").first.bounding_box()
    assert btn and btn['x']+btn['width']<=width and btn['height']>=44, btn
    page.screenshot(path=f"/tmp/tag-{width}.png")
    page.check('input[name=c7][value="2"]')
    page.fill("#n7","11")
    page.reload()
    click("Resume · Fresh Co")
    assert page.input_value("#n7")=="11"
    tag["status"]="done"
    task["status"]="done"
    task["answer"]=dict(count=11)
    click("Done for now")
    page.wait_for_selector("#dlv-bar button",state="detached")
    assert "Resume" not in page.inner_text("#work-summary")
    click("Record markdown check")
    page.fill("#nf-body","Two left, check with Josh")
    page.evaluate("Promise.all([noteSave(0),noteSave(0)])")
    page.get_by_text("Checked ",exact=False).first.wait_for()
    assert len(writes)==1 and len(notes["open"])==1
    click("Ask Josh")
    page.fill("#nf-body","Which label should I print?")
    click("Sam")
    page.get_by_text("Ask Josh: Which label should I print?",exact=True).wait_for()
    fits()
    if owner:
        page.click("#tab-josh")
        page.wait_for_selector(".question")
        fits()
        page.wait_for_selector("#owner-aged summary")
        page.click(".question")
        page.wait_for_selector("#note2")
    else:
        assert "Waiting for Josh" in page.inner_text("#note2")
        assert not page.locator("#note2 button").count()
        assert "/owner/aged-jobs" not in reads
        assert not page.is_visible("#tab-josh")
    page.click("#tab-find")
    page.click("#fc-history")
    page.evaluate("scanBarcode=cb=>cb('12345678');scanHistory()")
    page.locator("#history-list .big").click()
    page.wait_for_selector("#history-rows .card")
    assert reads.count("/product-history/2")==1 and "/recent-deliveries" not in reads
    assert ("$22" in page.inner_text("#history-rows"))==owner
    fits()
    assert writes==["/notes/1/check","/notes"]
    print(width,"owner" if owner else "staff","passed")
    page.close()

if __name__=="__main__":
    with sync_playwright() as p:
        browser=p.chromium.launch(executable_path=which("chromium"))
        for width,owner in [(390,True),(768,False),(320,False)]:
            check(browser,width,owner)
        browser.close()
