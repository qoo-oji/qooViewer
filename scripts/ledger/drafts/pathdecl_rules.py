"""String/URL の宣言の判定の下書き: 名前と型の規則で候補を 1 つ出す(正は tables/path-decls.tsv)。"""
import json,re,collections
R=[]
def rule(cls,kind,name_rx,type_rx=None): R.append((cls,kind,re.compile(name_rx,re.I),re.compile(type_rx) if type_rx else None))
# 型が URL のもの(Web の URL は名前で除く)
rule("パスでない","*",r"^(feedurl|appcasturl|endpoint|requesturl|serverurl|baseurl|weburl|helpurl|releasenotesurl)$",r"\bURL\b")
rule("パス","*",r".*",r"^\[?(URL|NSURL)\??\]?\??$|^Set<URL>|\[URL ?:|: URL\]|^\(URL|URL\)\??$")
# 名前でパスと分かる String
rule("パス","*",r"^(.*path.*|bookids?|forbookids?|oldbookid|newbookid|.*bookid.*|.*folder.*|.*directory.*|.*dir|roots?|.*location.*|.*url.*|.*urls|pagekeys?|.*pagekey.*|sortkeys?|.*prefix(es)?|.*spelling.*|.*mount.*|destination|.*source(path|url)?|sources|target(path)?|.*entrypath.*|archive(path)?|lastpagekey|coverpagekey|shelfcoverpagekey|.*paths|recordedpath|resolved|item(path)?s?|parent|home|volume(path)?|base(path)?|under|into|from|to|at|of|in|existing|excluded.*|protected.*|watched.*|candidates?)$",r"String|Substring|NSString")
rule("パスの部分","*",r"^(.*name.*|.*filename.*|.*extension.*|basename|stem|component.*|leaf)$",r"String|Substring|NSString")
rule("パスでない","*",r"^(title|.*title.*|text|message|.*message.*|label|.*label.*|help|.*description.*|id|ids|.*uuid.*|rawvalue|value|key|.*key|defaultskey|forkey|.*identifier.*|series.*|author.*|genre|event|info|query|searchtext|symbol|systemimage|localization|format|pattern|.*rule.*|.*preset.*|.*language.*|.*locale.*|mode|kind|type|.*type|reason|detail|note|comment|prompt|caption|placeholder|.*hint.*|.*tag.*|.*color.*|.*font.*|.*version.*|.*hash.*|.*digest.*|.*encoding.*|.*mime.*|.*uti.*|.*category.*|arguments?|arg[0-9]+|separator|delimiter|.*character.*|string|str|s|word|words|token.*|.*count.*|.*date.*|.*time.*|.*sort.*|selection|selecting|.*field.*|.*column.*|volume|seriesindex|.*index|.*order.*|pagerotations|pageorder.*|.*facet.*|.*shelf.*|.*grouping.*|.*filter.*|.*search.*|.*display.*|.*summary.*|.*status.*|.*error.*|.*problem.*|.*warning.*|isregistered|.*cover.*)$",r"String|Substring|NSString")
def candidate(kind,name,t):
    if "->" in t: return "関数型"
    for cls,k,nrx,trx in R:
        if (k=="*" or k==kind) and nrx.search(name) and (trx is None or trx.search(t)): return cls
    return "?"
