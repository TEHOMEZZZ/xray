# -*- coding: utf-8 -*-
import json
import os
import urllib.request
import urllib.parse

# =========================
# 环境变量
# =========================
A_CORPID = os.getenv("A_CORPID")
A_CORPSECRET = os.getenv("A_CORPSECRET")

LB_CORPID = os.getenv("LB_CORPID")
LB_CORPSECRET = os.getenv("LB_CORPSECRET")

# 代理，形如：
# http://user:pass@host:port
# 没有认证则：
# http://host:port
HTTP_PROXY = os.getenv("HTTP_PROXY")
HTTPS_PROXY = os.getenv("HTTPS_PROXY")

# =========================
# A公司源表
# =========================
A_DOCID = "dc8AR09rIVk5Zr1qCaBr2nFjHIcuR83ECaNaRdjSxWCcb80HMEllOYMN8FERp7XP-DmEBfu2JtTTUwPS1A1TIT7w"
A_SHEET_ID = "q979lj"
A_VIEW_ID = "vukaF8"

# =========================
# 老板表
# =========================
LB_DOCID = "dc5RHhodYmbQNMhT50nqHz-Dll3GDHkENVwP0V-VKwj2maFxhcw4n-p9Q_CzCdKPXa9KzuYGbBF4SFqSd31O-paw"
LB_SHEET_ID = "q979lj"

# =========================
# A公司字段标题（读取时用标题）
# =========================
A_FIELD_TEXT = "文本"
A_FIELD_SINGLE = "单选"
A_FIELD_PERSON = "人员"
A_FIELD_NUMBER = "数字"
A_FIELD_DATE = "日期"

# =========================
# 老板表字段ID（写入时用字段ID）
# =========================
LB_FIELD_TEXT = "f04Gwj"
LB_FIELD_SINGLE = "ftQMc5"
LB_FIELD_PERSON = "ftk5Tx"
LB_FIELD_NUMBER = "ffFwIh"
LB_FIELD_DATE = "fn8TJd"

SYNC_PERSON_FIELD = False

def build_opener():
    proxies = {}
    if HTTP_PROXY:
        proxies["http"] = HTTP_PROXY
    if HTTPS_PROXY:
        proxies["https"] = HTTPS_PROXY

    if proxies:
        proxy_handler = urllib.request.ProxyHandler(proxies)
        opener = urllib.request.build_opener(proxy_handler)
    else:
        opener = urllib.request.build_opener()

    return opener

def http_get(url):
    opener = build_opener()
    req = urllib.request.Request(url, method="GET")
    with opener.open(req, timeout=30) as resp:
        return resp.read().decode("utf-8")

def http_post(url, data):
    opener = build_opener()
    body = json.dumps(data, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST"
    )
    with opener.open(req, timeout=30) as resp:
        return resp.read().decode("utf-8")

def get_access_token(corpid, corpsecret):
    params = urllib.parse.urlencode({
        "corpid": corpid,
        "corpsecret": corpsecret
    })
    url = "https://qyapi.weixin.qq.com/cgi-bin/gettoken?" + params
    text = http_get(url)
    result = json.loads(text)

    if result.get("errcode") != 0:
        raise Exception(f"获取 token 失败: {result}")

    return result["access_token"]

def get_records(access_token, docid, sheet_id, view_id=None):
    url = f"https://qyapi.weixin.qq.com/cgi-bin/wedoc/smartsheet/get_records?access_token={access_token}"
    payload = {
        "docid": docid,
        "sheet_id": sheet_id
    }
    if view_id:
        payload["view_id"] = view_id

    text = http_post(url, payload)
    result = json.loads(text)

    if result.get("errcode") != 0:
        raise Exception(f"读取记录失败: {result}")

    return result

def delete_records(access_token, docid, sheet_id, record_ids):
    if not record_ids:
        return {"errcode": 0, "errmsg": "ok", "deleted": 0}

    url = f"https://qyapi.weixin.qq.com/cgi-bin/wedoc/smartsheet/delete_records?access_token={access_token}"
    payload = {
        "docid": docid,
        "sheet_id": sheet_id,
        "record_ids": record_ids
    }

    text = http_post(url, payload)
    result = json.loads(text)

    if result.get("errcode") != 0:
        raise Exception(f"删除记录失败: {result}")

    return result

def add_records(access_token, docid, sheet_id, add_records_list):
    if not add_records_list:
        return {"errcode": 0, "errmsg": "ok", "added": 0}

    url = f"https://qyapi.weixin.qq.com/cgi-bin/wedoc/smartsheet/add_records?access_token={access_token}"
    payload = {
        "docid": docid,
        "sheet_id": sheet_id,
        "key_type": "CELL_VALUE_KEY_TYPE_FIELD_ID",
        "records": add_records_list
    }

    text = http_post(url, payload)
    result = json.loads(text)

    if result.get("errcode") != 0:
        raise Exception(f"新增记录失败: {result}")

    return result

def build_lb_records_from_a(a_records):
    add_records_list = []

    for r in a_records:
        values = r.get("values", {})

        if not values:
            continue

        lb_values = {}

        if A_FIELD_TEXT in values and values[A_FIELD_TEXT]:
            lb_values[LB_FIELD_TEXT] = values[A_FIELD_TEXT]

        if A_FIELD_SINGLE in values and values[A_FIELD_SINGLE]:
            lb_values[LB_FIELD_SINGLE] = values[A_FIELD_SINGLE]

        if SYNC_PERSON_FIELD and A_FIELD_PERSON in values and values[A_FIELD_PERSON]:
            lb_values[LB_FIELD_PERSON] = values[A_FIELD_PERSON]

        if A_FIELD_NUMBER in values and values[A_FIELD_NUMBER] not in ("", None):
            lb_values[LB_FIELD_NUMBER] = values[A_FIELD_NUMBER]

        if A_FIELD_DATE in values and values[A_FIELD_DATE]:
            lb_values[LB_FIELD_DATE] = values[A_FIELD_DATE]

        if not lb_values:
            continue

        add_records_list.append({
            "values": lb_values
        })

    return add_records_list

def split_list(data, size):
    for i in range(0, len(data), size):
        yield data[i:i + size]

def run_sync():
    if not A_CORPID or not A_CORPSECRET:
        return {"success": False, "error": "缺少环境变量 A_CORPID 或 A_CORPSECRET"}

    if not LB_CORPID or not LB_CORPSECRET:
        return {"success": False, "error": "缺少环境变量 LB_CORPID 或 LB_CORPSECRET"}

    if LB_DOCID == "这里填老板表真实DOCID":
        return {"success": False, "error": "请先把 LB_DOCID 改成老板表真实 DOCID"}

    a_token = get_access_token(A_CORPID, A_CORPSECRET)
    a_result = get_records(a_token, A_DOCID, A_SHEET_ID, A_VIEW_ID)
    a_records = a_result.get("records", [])

    lb_token = get_access_token(LB_CORPID, LB_CORPSECRET)
    lb_result = get_records(lb_token, LB_DOCID, LB_SHEET_ID)
    lb_records = lb_result.get("records", [])

    lb_record_ids = [r.get("record_id") for r in lb_records if r.get("record_id")]

    delete_results = []
    for batch in split_list(lb_record_ids, 200):
        delete_results.append(delete_records(lb_token, LB_DOCID, LB_SHEET_ID, batch))

    add_records_list = build_lb_records_from_a(a_records)

    add_results = []
    for batch in split_list(add_records_list, 200):
        add_results.append(add_records(lb_token, LB_DOCID, LB_SHEET_ID, batch))

    return {
        "success": True,
        "a_total": len(a_records),
        "lb_old_total": len(lb_records),
        "deleted_total": len(lb_record_ids),
        "added_total": len(add_records_list),
        "sync_person_field": SYNC_PERSON_FIELD,
        "preview_first": add_records_list[0] if add_records_list else {},
        "delete_results": delete_results,
        "add_results": add_results,
        "proxy_enabled": bool(HTTP_PROXY or HTTPS_PROXY)
    }

if __name__ == "__main__":
    print(json.dumps(run_sync(), ensure_ascii=False))