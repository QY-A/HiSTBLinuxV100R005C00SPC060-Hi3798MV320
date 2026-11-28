#!/usr/bin/env python3
# Nexus WatchStore 每日签到+抽奖。纯API。输出 RESULT=XXX 供上层解析。
import os, json, urllib.request, ssl
BASE="https://ws.fseatech.cn/api"
TOKEN_FILE=os.environ.get("WS_TOKEN_FILE","/data/home/ws/ws_token.txt")
def req(method, path, token):
    url=BASE+path
    data=None
    headers={"Authorization":"Bearer "+token,"User-Agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36"}
    if method=="POST":
        data=b""; headers["Content-Type"]="application/json"
    r=urllib.request.Request(url, data=data, headers=headers, method=method)
    ctx=ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
    with urllib.request.urlopen(r, timeout=30, context=ctx) as resp:
        return json.loads(resp.read().decode("utf-8"))
def main():
    token=open(TOKEN_FILE,encoding="utf-8").read().strip()
    if not token:
        print("RESULT=AUTH_FAIL 无token"); return
    try:
        info=req("GET","/points/info",token)
    except Exception as e:
        print("RESULT=AUTH_FAIL info异常 %s"%str(e)[:80]); return
    if info.get("code")!=0:
        print("RESULT=AUTH_FAIL info返回 %s"%(info.get("message") or info)); return
    d=info["data"]
    signed = d.get("checkedInToday")
    drawn = d.get("luckyWheelDrawn") or (not d.get("luckyWheelAvailable") and d.get("luckyWheelDrawn"))
    actions=[]
    # 签到
    if not signed:
        try:
            r=req("POST","/points/checkin",token)
            if r.get("code")==0:
                actions.append("签到成功(得%d积分)"%r.get("data",{}).get("points",0))
                signed=True
            else:
                actions.append("签到失败:%s"%(r.get("message") or r))
        except Exception as e:
            actions.append("签到异常:%s"%str(e)[:60])
    else:
        actions.append("今日已签到")
    # 抽奖（重新取info确认可抽）
    try:
        info2=req("GET","/points/info",token)
        d2=info2.get("data",{})
        if d2.get("luckyWheelAvailable") and not d2.get("luckyWheelDrawn"):
            r=req("POST","/points/lucky-wheel/spin",token)
            if r.get("code")==0:
                prize=r.get("data",{}).get("label") or r.get("data",{}).get("name") or "奖品"
                actions.append("抽奖成功(%s)"%prize)
            else:
                actions.append("抽奖失败:%s"%(r.get("message") or r))
        else:
            actions.append("今日已抽奖")
    except Exception as e:
        actions.append("抽奖异常:%s"%str(e)[:60])
    # 最终积分
    try:
        info3=req("GET","/points/info",token)
        pts=info3.get("data",{}).get("points")
    except: pts="?"
    ok = any("成功" in a for a in actions) or all(("已" in a) for a in actions)
    print("RESULT=%s | %s | 当前积分:%s"%("OK" if ok else "PART_FAIL", "；".join(actions), pts))
main()
