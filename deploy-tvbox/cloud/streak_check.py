"""检测与指定好友今日是否已有互动。输出机器可解析的状态行。
好友昵称通过环境变量 DOUYIN_TARGET 指定，默认占位符。"""
import asyncio, sys, re, json, os
sys.path.insert(0, "/data/home/dy")
from app.browser import open_douyin
from app.config import load_settings

TARGET = os.environ.get("DOUYIN_TARGET", "好友昵称")
# 今天的时间标记（会话行 timeStr 出现这些=今天互动过）
TODAY_PAT = re.compile(r'(刚刚|今天|今日|\d+\s*秒前|\d+\s*分钟前|\d+\s*小时前|^\d{1,2}:\d{2}$)')

async def read_target_row(page):
    return await page.evaluate('''(target) => {
        const out = {found:false};
        document.querySelectorAll('[class*="ConversationItemtitleWrapper"]').forEach(w=>{
            const t = w.querySelector('[class*="ConversationItemtitle"]');
            if(t && t.innerText.trim()===target){
                const timeEl = w.querySelector('[class*="timeStr"]');
                const streak = w.querySelector('[class*="streak"]');
                const flame = w.querySelector('img[class*="Streakicon"], img[class*="streak"]');
                out.found = true;
                out.time = timeEl ? timeEl.innerText.trim() : null;
                out.hasStreak = !!streak;
                out.streakText = streak ? streak.innerText.trim() : null;
                out.flameSrc = flame ? flame.getAttribute('src') : null;
            }
        });
        return out;
    }''', TARGET)

async def main():
    settings = load_settings()
    try:
        async with open_douyin(settings) as sess:
            page = sess.page
            await page.goto("https://www.douyin.com/chat", wait_until="domcontentloaded", timeout=45000)
            # 等会话列表加载（骨架屏消失），最多 30 秒
            row = {"found": False}
            for i in range(30):
                await page.wait_for_timeout(1000)
                row = await read_target_row(page)
                if row.get("found"):
                    break
            if not row.get("found"):
                print("STATUS=AUTH_FAIL")  # 列表没出来：登录失效或加载失败
                print("TIME=")
                return
            time_str = (row.get("time") or "").strip()
            is_today = bool(TODAY_PAT.search(time_str))
            print("STATUS=INTERACTED" if is_today else "STATUS=NO_INTERACT")
            print("TIME=" + time_str)
            print("STREAK=" + str(row.get("streakText")))
            print("HAS_STREAK=" + str(row.get("hasStreak")))
    except Exception as e:
        print("STATUS=AUTH_FAIL")
        print("ERR=" + str(e)[:200])

asyncio.run(main())
