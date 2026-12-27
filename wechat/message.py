import re
from datetime import datetime, timedelta

from .binding import Binding
from .ledger import CN, Expired, category, cents, line, recognize, version
from .session import digest

HELP = """我是小蓝助手，可以试试：
1. 记账　发送「早餐12元，地铁3元」、语音或截图
2. 查账　本月支出、上月收入、今天明细、消费分析、查 咖啡
3. 改账　先查明细，再发「修改1 金额15」「修改1 分类交通」「删除1」
4. 分类　查看分类、新建分类 咖啡、查看规则、添加规则 餐饮 早餐,面包、删除规则 2
5. 账号　我的账号、解除绑定、撤销授权、清除识别资料
发送「怎么修改分类」等问题查看操作步骤。"""
GUIDE = [
    (
        ("关键词", "规则"),
        "1. 分类 → 关键词匹配。\n2. 新增规则，例如「餐饮」填 早餐,面包。每条最多300个词。\n3. 从上到下取第一个匹配，保存后重算历史账单。手动分类优先。",
    ),
    (
        ("分类",),
        "1. 在 APP 打开「分类」。\n2. 长按分类可改名称和图标。\n3. 改一笔账的分类可先发「今天明细」，再发「修改1 分类餐饮」。",
    ),
    (
        ("同步", "备份", "上云"),
        "1. APP「我的 → 云账号与安全」登录或升级。\n2. 开启云同步，在账本下拉刷新。\n3. 微信只读写绑定的云账本，不会读取纯本地账本。",
    ),
    (
        ("统计", "分析", "查询", "查账"),
        "发送「本月支出」「上月收入」「消费分析」或「查 咖啡」。未定义时间的账单不计入收支，发「全部明细」可查看。",
    ),
    (
        ("主题", "昵称"),
        "在 APP 的「我的」顶部点个人信息改昵称，进入「主题与外观」切换颜色。",
    ),
    (
        ("删除", "修改", "编辑"),
        "先发送「今天明细」，按编号发「修改1 金额15」「修改1 备注早餐」「删除1」。检查预览后再确认。",
    ),
    (
        ("记账", "图片", "截图", "语音"),
        "直接发「今天8点早餐12元」、一张截图或语音。核对明细后按提示确认。时间不明会留空，请补充时间。",
    ),
    (
        ("绑定", "注册", "登录", "密码"),
        "发送「绑定」打开验证页。请在安全页填写邮箱验证码，聊天里只发送带「绑定」前缀的绑定码。",
    ),
]


def preview(rows, phase, skipped):
    start = phase * 4
    part = rows[start : start + 4]
    title = f"共 {len(rows)} 笔 · 跳过 {skipped} 笔重复 · 第 {start + 1}–{start + len(part)} 笔"
    lines = [f"{start + i + 1}. {r}" for i, r in enumerate(part)]
    prompt = (
        "回复「下一页」继续核对。"
        if start + 4 < len(rows)
        else "回复「确认」保存全部。"
    )
    return (
        title
        + "\n"
        + "\n".join(lines)
        + "\n"
        + prompt
        + "可回复「排除 1,2」或「取消」。10 分钟有效。"
    )


def query(text, rows, prefs):
    now = datetime.now(CN).date()
    month = now.replace(day=1)
    date = next(
        (
            v
            for k, v in [
                ("今天", str(now)),
                ("昨天", str(now - timedelta(days=1))),
                ("上月", str(month - timedelta(days=1))[:7]),
                ("上个月", str(month - timedelta(days=1))[:7]),
                ("全部", ""),
                ("所有", ""),
            ]
            if k in text
        ),
        str(now)[:7],
    )
    keyword = text[2:].strip() if text.startswith("查 ") else ""
    if not keyword and "多少" in text:
        keyword = next(
            (
                c
                for c in sorted(prefs["categories"], key=len, reverse=True)
                if c in text
            ),
            "",
        )

    kind = next((k for k in ("支出", "收入") if k in text and not keyword), "")
    selected = [
        r
        for r in rows
        if (r["time"] or "").startswith(date)
        and (not kind or r["kind"] == kind)
        and keyword.lower() in (r["note"] + category(r, prefs)).lower()
    ]
    selected.sort(key=lambda r: (r["time"] or "", r["stamp"]), reverse=True)

    def total(k):
        return sum(r["cents"] for r in selected if r["kind"] == k and r["time"]) / 100

    head = f"{date or '全部'} · {len(selected)} 笔"
    for k in ("支出", "收入"):
        if not kind or k == kind:
            head += f" · {k} {total(k):.2f} 元"
    if "分析" in text or "排行" in text:
        sums = {}
        for r in selected:
            if r["time"] and r["kind"] == "支出":
                c = category(r, prefs)
                sums[c] = sums.get(c, 0) + r["cents"]
        for c, n in sorted(sums.items(), key=lambda item: -item[1])[:5]:
            head += f"\n{c} {n / 100:.2f} 元 · {n / max(1, total('支出')):.1f}%"
    return head, selected


class Assistant:
    def __init__(self, store, api, wx, transcribe=None):
        self.s, self.api, self.wx, self.transcribe = store, api, wx, transcribe
        self.binding = Binding(store, api)

    def handle(self, msg):
        peer = digest(msg["open_kfid"] + ":" + msg["external_userid"])
        auth = self.s.get("bound:" + peer)
        try:
            return self.respond(peer, auth, msg)
        except Expired:
            if auth:
                self.binding.forget(peer, auth)
            return "云账号登录已失效。" + self.binding.invite(peer)
        except ValueError as e:
            return (
                str(e) if type(e) is ValueError and str(e) else "格式不正确，请重试。"
            )

    def respond(self, peer, auth, msg):
        s = self.s
        t = msg.get("text", {}).get("content", "").strip()

        def get(k):
            return s.get(k + ":" + peer)

        def put(k, v, ttl=600):
            s.put(k + ":" + peer, v, ttl)

        def draft(title, **data):
            put("pending", dict(title=title, **data))
            return title + "\n10 分钟内回复「确认」执行，或回复「取消」。"

        t = re.sub(
            r"^(?:请帮我|麻烦帮我|请你|帮我|请)(?=查|看|删|改|分析|统计|记一笔)", "", t
        )
        t = re.sub(r"^删除第?\s*(\d+)\s*笔$", r"删除\1", t)
        t = re.sub(
            r"^(?:把|将)?第?(\d+)笔(?:的)?(金额|分类|备注|时间)改(?:为|成)",
            r"修改\1 \2",
            t,
        )
        if t in ("帮助", "菜单", "使用说明", "你好", "?", "？"):
            return HELP if auth else self.binding.invite(peer)
        if re.search("怎么|如何|哪里|怎样|教程|在哪", t):
            return next(
                (answer for keys, answer in GUIDE if any(w in t for w in keys)), HELP
            )
        if t == "取消":
            for k in ("pending", "request", "link", "proof"):
                put(k, None)
            return "已取消待办操作。"
        if not auth:
            m = re.fullmatch(r"绑定\s*([0-9a-fA-F]{8})", t)
            if m:
                return self.binding.confirm(peer, m[1].upper())
            return self.binding.invite(peer)
        me = self.api.call("me", {}, auth)
        if me["id"] != auth["id"] or get("bound") != auth:
            raise Expired()
        if t == "找回密码":
            return self.binding.invite(peer)
        if t in ("我的账号", "绑定", "登录", "注册"):
            return "已绑定云账号 " + me["name"] + "。需要切换请先发送「解除绑定」。"
        pending = get("pending")
        device = digest("wechat:" + peer)
        if pending and pending["action"] == "入账":
            lines = pending["lines"]
            if t == "下一页" or t.startswith("排除"):
                if t == "下一页":
                    if (pending["page"] + 1) * 4 < len(lines):
                        pending["page"] += 1
                else:
                    if not re.fullmatch(r"排除\s*\d{1,3}(?:[,， ]+\d{1,3})*", t):
                        return "示例：排除 1,2"
                    excluded = {int(i) - 1 for i in re.findall(r"\d+", t)}
                    if min(excluded) < 0 or max(excluded) >= len(lines):
                        return "请核对编号。"
                    if len(excluded) == len(lines):
                        put("pending", None)
                        return "已全部排除，没有入账。"
                    pending["page"] = 0
                    lines = pending["lines"] = [
                        v for i, v in enumerate(lines) if i not in excluded
                    ]
                    pending["change"]["entries"] = [
                        v
                        for i, v in enumerate(pending["change"]["entries"])
                        if i not in excluded
                    ]
                pending["title"] = preview(lines, pending["page"], pending["skipped"])
                put("pending", pending)
                return pending["title"]
            if t in ("确认", "确认入账") and (pending["page"] + 1) * 4 < len(lines):
                return "还有未核对的记录，请回复「下一页」。"
        if t in ("确认", "确认入账", "确认删除"):
            if not pending:
                return "没有待确认的操作，或预览已过期。"
            if t != "确认" and pending["action"] != t[2:]:
                return "确认指令与待办不符，请核对预览。"
            action = pending["action"]
            put("pending", None)
            if action == "unbind":
                self.api.call("logout", {}, auth)
                self.binding.forget(peer, auth)
                return "已解除绑定，云端账单保留。"
            if action == "clear":
                self.api.call("clear", {"deviceKey": device}, auth)
                put("request", None)
                return "已清除当前云账号在 useai 的识别资料，账单保留。"
            result = self.api.sync(
                auth, cursor=pending["cursor"], requireCurrent=True, **pending["change"]
            )
            ops = {r["op"] for r in result["entries"]} | {result["prefs"]["op"]}
            if not all(
                r["op"] in ops
                for r in pending["change"].get(
                    "entries", [pending["change"].get("prefs")]
                )
            ):
                return "同步遇到冲突，请重新查询最新账单。"
            put("list", None)
            return "已完成" + action + "，已写入云账本。"
        if t == "撤销授权":
            for k in ("consent", "request", "pending"):
                put(k, None)
            return "已撤销微信 AI 授权，已取消待处理识别。"
        if pending:
            return "请先处理上一项操作。\n" + pending["title"]
        if t in ("解除绑定", "解绑"):
            return draft(
                "解除与 " + me["name"] + " 的绑定？云端账单保留。", action="unbind"
            )
        if t == "清除识别资料":
            return draft(
                "清除该账号在 useai 的所有未过期图片、文字和结果？", action="clear"
            )
        book = self.api.sync(auth)
        prefs = book["prefs"]
        rows = [r for r in book["entries"] if not r["deleted"]]

        def propose(title, action, **change):
            return draft(title, action=action, change=change, cursor=book["cursor"])

        if t in ("分类", "查看分类", "我的分类"):
            return "当前分类：" + "、".join(prefs["categories"])[:500]
        if t in ("查看规则", "规则", "关键词"):
            rules = prefs["rules"]
            return (
                "\n".join(
                    f"{i + 1}. {r['category']} · {r['word'][:50]}"
                    for i, r in enumerate(rules[:8])
                )
                or "还没有关键词规则。"
            ) + f"\n共 {len(rules)} 条，完整列表见 APP 分类页。"
        if t.startswith(("新建分类 ", "添加规则 ", "删除规则 ")):
            p = {**prefs, **version(prefs)}
            values = t.split(maxsplit=2)
            if t.startswith("新建"):
                name = t[5:].strip()
                if (
                    not 1 <= len(name) <= 40
                    or name in [*p["categories"], "未分类"]
                    or len(p["categories"]) >= 500
                ):
                    return "分类重名、超出 40 字或已达 500 个分类。"
                p["categories"] = [*p["categories"], name]
                p["icons"] = {**p.get("icons", {}), name: "🏷️"}
            elif t.startswith("添加"):
                if len(values) != 3 or values[1] not in p["categories"]:
                    return "请使用已有分类，例如「添加规则 餐饮 早餐,咖啡」。"
                words = [w.strip() for w in re.split("[，,]", values[2]) if w.strip()]
                if not 1 <= len(words) <= 300 or any(len(w) > 40 for w in words):
                    return "每条需 1–300 个关键词，每个不超过 40 字，请删减或拆分。"
                if (
                    len(words) + sum(r["word"].count(",") + 1 for r in p["rules"])
                    > 1000
                ):
                    return "全部规则合计最多 1000 个关键词。"
                if len(t) > 450:
                    return "本条无法在微信完整预览，请在 APP 的关键词匹配页添加。"
                p["rules"] = [
                    *p["rules"],
                    {"category": values[1], "word": ",".join(words), "enabled": True},
                ]
            else:
                if not values[1].isdigit() or not 1 <= int(values[1]) <= len(
                    p["rules"]
                ):
                    return "请先发送「查看规则」，再使用对应编号。"
                p["rules"] = p["rules"].copy()
                removed = p["rules"].pop(int(values[1]) - 1)
                if len(removed["word"]) > 400:
                    return "规则较长，请在 APP 核对完整内容后删除。"
                t += " " + removed["category"] + " · " + removed["word"]
            return propose(t + "\n保存后历史账单会重新匹配。", "分类设置", prefs=p)
        edit = re.fullmatch(
            r"(修改|删除)\s*(\d{1,5})(?:\s*(金额|备注|分类|时间)\s*(.+))?", t
        )
        if edit:
            listing = get("list")
            i = int(edit[2]) - 1
            if not listing or not 0 <= i < len(listing):
                return "请先查询明细，再按列表编号操作。"
            row = next((r for r in rows if r["op"] == listing[i]), None)
            if not row:
                return "这笔账单已变化，请重新查询。"
            change = {**row, **version(row)}
            if edit[1] == "删除":
                if edit[3]:
                    return "删除请只发「删除」和编号。"
                change["deleted"] = True
            elif edit[3] == "金额":
                change["cents"] = cents(edit[4].rstrip("元"))
            elif edit[3] == "备注" and len(edit[4]) <= 80:
                change["note"] = edit[4]
            elif edit[3] == "分类" and edit[4] in prefs["categories"]:
                change["manual"] = edit[4]
            elif edit[3] == "时间":
                try:
                    change["time"] = datetime.strptime(
                        edit[4], "%Y-%m-%d %H:%M:%S"
                    ).strftime("%Y-%m-%d %H:%M:%S")
                except ValueError:
                    return "时间示例：修改1 时间2026-12-01 08:30:00"
            else:
                return "请填写已有分类、金额、时间或不超过80字的备注，例如「修改1 金额15」。"
            title = edit[1] + " · " + line(row, prefs)
            if not change["deleted"]:
                title += "\n改为 " + line(change, prefs)
            return propose(title, edit[1], entries=[change])
        if t.startswith(
            ("删除", "修改", "新建", "添加", "清空", "转账", "绑定", "注销")
        ):
            return HELP
        if t in ("下一页", "上一页"):
            last = get("page")
            if not last or last["cursor"] != book["cursor"]:
                return "请先重新查询明细。"
            page = max(0, last["index"] + (1 if t == "下一页" else -1))
            t = last["text"]
        else:
            page = 0
        if re.search(
            "明细|分析|排行|花了多少|花多少|多少钱|总共|账单查询|查询|查一下|看看|统计|收入多少|支出多少|开销|消费情况|^查 |^(今天|昨天|上月|本月|上个月|这个月|全部)?(收入|支出)$",
            t,
        ):
            head, selected = query(t, rows, prefs)
            if not selected:
                put("list", None)
                put("page", None)
                return head + "，没有匹配的账单。"
            page = min(page, (len(selected) - 1) // 4)
            put("page", {"cursor": book["cursor"], "index": page, "text": t})
            show = selected[page * 4 : page * 4 + 4]
            put("list", [r["op"] for r in show])
            return (
                head
                + "\n"
                + "\n".join(f"{i + 1}. " + line(r, prefs) for i, r in enumerate(show))
                + "\n"
                + (
                    f"第 {page + 1}/{(len(selected) + 3) // 4} 页，可发「上一页」「下一页」。"
                    if len(selected) > 4
                    else ""
                )
                + "回复「修改1 金额15」可修改第1笔。"
            )
        if re.fullmatch(r"\d{6}", t) or re.search("验证码|密码|密钥", t):
            return "请勿在聊天中发送密码、验证码或密钥。"
        if t == "同意识别":
            msg = get("request")
            if not msg:
                return "没有待识别内容，请重新发送。"
            put("consent", True, 14 * 86400)
            put("request", None)
            t = msg.get("text", {}).get("content", "")
        elif msg["msgtype"] == "text" and not re.search(r"\d|元|块", t):
            return HELP
        if msg["msgtype"] == "voice" and not self.transcribe:
            return "语音转写还未开通，可用微信「转文字」后发送。"
        if not get("consent"):
            put("request", msg)
            return (
                "1. 本次文字、图片或语音转写文字和分类规则会交给 useai 识别。\n"
                "2. 识别资料最多保留24小时，可发「清除识别资料」。账号、设备标识和调用记录保留30天。\n"
                "3. 回复「同意识别」继续，当前绑定期间不重复询问。可发「撤销授权」或「取消」。"
            )
        image = msg["msgtype"] == "image"
        if image:
            t = self.wx.media(msg["image"]["media_id"])
        if msg["msgtype"] == "voice":
            t = self.transcribe(self.wx.media(msg["voice"]["media_id"]))
        entries, skipped = recognize(self.api, auth, device, book, t, image)
        if not entries:
            return f"没有可入账的新记录，跳过 {skipped} 笔重复。请补充金额和时间。"
        lines = [line(r, prefs) for r in entries]
        title = preview(lines, 0, skipped)
        put(
            "pending",
            {
                "title": title,
                "action": "入账",
                "lines": lines,
                "page": 0,
                "skipped": skipped,
                "cursor": book["cursor"],
                "change": {"entries": entries},
            },
        )
        return title
