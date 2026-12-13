"""記号の JSON から String/URL を含む宣言を、USR の鍵つきで書き出す。引数: 記号の JSON のフォルダ(複数) 出力
宣言の種類: prop(プロパティ・変数)・param(引数。鍵 = 関数の USR#位置)・ret(戻り値。鍵 = 関数の USR#ret)・case(関連値を持つ enum の case)。
生成物(文字列・アセットの記号)は items.py が外す(記号の JSON には定義の場所が無いので、インデックスの定義のファイルで決める)。"""
import json,glob,re,sys,collections
dirs=sys.argv[1:-1]; out=sys.argv[-1]
def stringish(t): return bool(re.search(r"\b(String|URL|NSString|Substring)\b",t))
rows=[]
for d in dirs:
    for f in sorted(glob.glob(d+"/*.json")):
        mod=json.load(open(f))["module"]["name"]
        for s in json.load(open(f))["symbols"]:
            k=s["kind"]["identifier"]; path=".".join(s["pathComponents"]); u=s["identifier"]["precise"]
            if k in("swift.property","swift.type.property","swift.var"):
                d2="".join(x["spelling"] for x in s.get("declarationFragments",[]))
                t=d2.split(":",1)[1] if ":" in d2 else ""
                t=re.sub(r"\{.*","",t).strip()
                if stringish(t): rows.append((u,mod,"prop",path,s["names"]["title"],t))
            for i,p in enumerate(s.get("functionSignature",{}).get("parameters",[])):
                t="".join(x["spelling"] for x in p.get("declarationFragments",[]))
                t=t.split(":",1)[1].strip() if ":" in t else t
                if stringish(t): rows.append((f"{u}#{i}",mod,"param",path,p["name"],t))
            ret="".join(x["spelling"] for x in s.get("functionSignature",{}).get("returns",[]))
            if stringish(ret): rows.append((f"{u}#ret",mod,"ret",path,s["names"]["title"],ret.strip()))
            if k=="swift.enum.case":
                d2="".join(x["spelling"] for x in s.get("declarationFragments",[]))
                t=d2.split("(",1)[1].rsplit(")",1)[0] if "(" in d2 else ""
                if stringish(t): rows.append((u,mod,"case",path,s["names"]["title"],t))
c=collections.Counter(r[0] for r in rows)
dup=[k for k,n in c.items() if n>1]
with open(out,"w") as o:
    for r in rows: o.write("\t".join(r)+"\n")
print("decls",len(rows),"unique keys",len(c),"dup",len(dup)); [print(" DUP",d) for d in dup[:10]]
