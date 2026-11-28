#!/usr/bin/env python3
# MT论坛(bbs.binmt.cc) 每日签到。输出 RESULT=xxx 供上层解析。
import asyncio, json, re, os, sys
from playwright.async_api import async_playwright
COOKIE_FILE=os.environ.get("MT_COOKIE_FILE", "/data/home/mt/mt_cookies.json")
URL="https://bbs.binmt.cc/k_misign-sign.html"
async def run():
    cookies=json.load(open(COOKIE_FILE,encoding="utf-8"))
    cl=[{"name":c["name"],"value":c["value"],"domain":c["domain"],"path":c.get("path","/")} for c in cookies]
    async with async_playwright() as pw:
        b=await pw.chromium.launch(headless=True, args=["--no-sandbox"])
        ctx=await b.new_context(locale="zh-CN",user_agent="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
        await ctx.add_cookies(cl)
        p=await ctx.new_page()
        await p.goto(URL, wait_until="networkidle", timeout=60000)
        await p.wait_for_timeout(2000)
        txt=await p.evaluate("()=>document.body.innerText")
        # 未登录判断
        if "立即登录" in txt or "请先登录" in txt or ("登录" in txt and "退出" not in txt and "积分" not in txt):
            print("RESULT=AUTH_FAIL"); await b.close(); return
        btn=await p.query_selector("#JD_sign")
        if not btn:
            # 无签到按钮 = 今日已签到
            m=re.search(r"今日已签到\D*(\d+)", txt) or re.search(r"连续签到\D*?(\d+)", txt)
            print("RESULT=ALREADY_SIGNED"); await b.close(); return
        href=await btn.get_attribute("href")
        r=await p.evaluate('''async (u)=>{try{const resp=await fetch(u,{credentials:'include'}); const t=await resp.text(); return {s:resp.status,t:t};}catch(e){return {s:0,t:String(e)}}}''', href)
        body=r["t"]
        # Discuz k_misign 成功返回通常含 "签到成功" 或 JSON {success}
        ok = ("签到成功" in body) or ('"success"' in body and '"error"' not in body[:80]) or (r["s"]==200 and "您今天还没有签到" not in body)
        # 二次确认
        await p.goto(URL, wait_until="networkidle", timeout=60000)
        await p.wait_for_timeout(1500)
        txt2=await p.evaluate("()=>document.body.innerText")
        btn2=await p.query_selector("#JD_sign")
        if not btn2:
            print("RESULT=SIGN_OK"); 
        elif ok:
            print("RESULT=SIGN_OK")
        else:
            print("RESULT=SIGN_FAIL status=%s body=%s"%(r["s"], body[:120].replace("\n"," ")))
        await b.close()
asyncio.run(run())
