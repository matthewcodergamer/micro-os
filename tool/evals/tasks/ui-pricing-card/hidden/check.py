import re, sys
from html.parser import HTMLParser
src = open(sys.argv[1] + "/index.html").read()
class P(HTMLParser):
    def __init__(self):
        super().__init__(); self.stack = []; self.plans = []; self.cur = None; self.in_pricing = 0; self.header = False
    def handle_starttag(self, tag, attrs):
        a = dict(attrs); cls = (a.get("class") or "").split()
        if tag == "header": self.header = True
        if a.get("id") == "pricing": self.in_pricing = 1
        elif self.in_pricing: self.in_pricing += 1 if tag not in ("br","img","input","meta") else 0
        if "plan" in cls and self.in_pricing:
            self.cur = {"cls": cls, "h3": "", "price": "", "li": 0, "button": "", "badge": "", "depth": self.in_pricing}; self.plans.append(self.cur)
        self.stack.append((tag, cls))
    def handle_endtag(self, tag):
        if self.stack: self.stack.pop()
        if self.in_pricing:
            if self.cur and self.in_pricing == self.cur["depth"]: self.cur = None
            self.in_pricing -= 1
    def handle_data(self, d):
        if not self.cur or not self.stack: return
        names = [t for t, _ in self.stack]; classes = [c for _, cs in self.stack for c in cs]
        if "h3" in names: self.cur["h3"] += d
        if "price" in classes: self.cur["price"] += d
        if "button" in names: self.cur["button"] += d
        if "badge" in classes: self.cur["badge"] += d
    def handle_startendtag(self, tag, attrs): pass
p = P(); p.feed(src)
for t, cls in []: pass
lis = re.findall(r'class="[^"]*\bplan\b[^"]*"(.*?)(?=class="[^"]*\bplan\b|</section>)', src, re.S)
assert p.header, "header was removed"
assert len(p.plans) == 3, f"expected 3 .plan cards inside #pricing, found {len(p.plans)}"
names = [x["h3"].strip() for x in p.plans]
assert names == ["Starter", "Pro", "Team"], names
prices = [re.sub(r"\s+", "", x["price"]) for x in p.plans]
assert prices == ["$0/mo", "$12/mo", "$29/mo"], prices
for x, n in zip(p.plans, names):
    assert " ".join(x["button"].split()) == f"Choose {n}", x["button"]
assert len(lis) == 3 and all(chunk.count("<li") >= 3 for chunk in lis), "each plan needs 3+ <li> features"
assert "featured" in p.plans[1]["cls"] and "featured" not in p.plans[0]["cls"] + p.plans[2]["cls"]
assert p.plans[1]["badge"].strip() == "Most popular"
assert re.search(r"@media[^{]*(max|min)-width\s*:\s*700px", src), "missing 700px media query"
css = " ".join(re.findall(r"<style[^>]*>(.*?)</style>", src, re.S))
btn = re.findall(r"button[^{]*\{([^}]*)\}", css)
assert any(re.search(r"(min-)?height\s*:\s*(4[4-9]|[5-9]\d)px", b) or re.search(r"padding\s*:\s*(1[2-9]|[2-9]\d)px", b) for b in btn), "buttons must be at least 44px tall"
assert "<script src" not in src and "stylesheet" not in src, "no external files"
print("ok")
