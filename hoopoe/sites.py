"""Websites to suggest as you type a site in a scope (0.44.55): scholarly sites by their address and their name, so
"plato.st" or "stanford enc" finds the Stanford Encyclopedia of Philosophy. Then, when the network answers, the web's
own: a company-and-site name service, for any site not listed here."""
from __future__ import annotations

import json
import re
import urllib.parse
import urllib.request

SITES = [
    ("plato.stanford.edu", "Stanford Encyclopedia of Philosophy"), ("iep.utm.edu", "Internet Encyclopedia of Philosophy"),
    ("rep.routledge.com", "Routledge Encyclopedia of Philosophy"), ("philpapers.org", "PhilPapers"), ("philarchive.org", "PhilArchive"),
    ("jstor.org", "JSTOR"), ("muse.jhu.edu", "Project MUSE"), ("arxiv.org", "arXiv"), ("ssrn.com", "SSRN"), ("pubmed.ncbi.nlm.nih.gov", "PubMed"),
    ("scholar.google.com", "Google Scholar"), ("books.google.com", "Google Books"), ("archive.org", "Internet Archive"), ("hathitrust.org", "HathiTrust"),
    ("en.wikipedia.org", "Wikipedia (English)"), ("fr.wikipedia.org", "Wikipédia (français)"), ("fa.wikipedia.org", "ویکی‌پدیا (فارسی)"),
    ("britannica.com", "Encyclopaedia Britannica"), ("oed.com", "Oxford English Dictionary"), ("oxfordreference.com", "Oxford Reference"),
    ("perseus.tufts.edu", "Perseus Digital Library"), ("gallica.bnf.fr", "Gallica (BnF)"), ("persee.fr", "Persée"), ("cairn.info", "Cairn.info"),
    ("openedition.org", "OpenEdition"), ("erudit.org", "Érudit"), ("hal.science", "HAL"), ("iranicaonline.org", "Encyclopædia Iranica"),
    ("referenceworks.brill.com", "Brill Reference Works (Encyclopaedia of Islam)"), ("noormags.ir", "Noormags"), ("magiran.com", "Magiran"),
    ("ensani.ir", "Ensani (پرتال جامع علوم انسانی)"), ("sid.ir", "SID"), ("academia.edu", "Academia.edu"), ("researchgate.net", "ResearchGate"),
    ("semanticscholar.org", "Semantic Scholar"), ("doaj.org", "Directory of Open Access Journals"), ("sciencedirect.com", "ScienceDirect"),
    ("link.springer.com", "SpringerLink"), ("tandfonline.com", "Taylor & Francis Online"), ("journals.sagepub.com", "SAGE Journals"),
    ("onlinelibrary.wiley.com", "Wiley Online Library"), ("cambridge.org", "Cambridge Core"), ("academic.oup.com", "Oxford Academic"),
    ("nature.com", "Nature"), ("science.org", "Science"), ("e-flux.com", "e-flux"), ("aeon.co", "Aeon"), ("lrb.co.uk", "London Review of Books"),
    ("nybooks.com", "The New York Review of Books"), ("sts-program.mit.edu", "MIT Program in STS"), ("4sonline.org", "Society for Social Studies of Science"),
    ("castac.org", "CASTAC"), ("culanth.org", "Cultural Anthropology"), ("hraf.yale.edu", "Human Relations Area Files"),
]


def clean(q: str) -> str:
    q = q.strip().lower()
    q = re.sub(r"^https?://", "", q)
    return re.sub(r"^www\.", "", q).rstrip("/")


def suggest(q: str, have: set[str] = frozenset(), web: bool = True) -> list[dict]:
    """Sites for what's typed: [{kind: site, value, label, title, count}], the listed ones first."""
    c = clean(q)
    if not c:
        return []
    words = c.split()
    def hit(domain: str, name: str) -> bool:
        n = name.lower()
        return domain.startswith(c) or ("." + c) in domain or n.startswith(c) or all(any(w2.startswith(w) for w2 in re.split(r"\W+", n)) for w in words)
    out = [{"kind": "site", "value": d, "label": d, "title": n, "count": ""} for d, n in SITES if d not in have and hit(d, n)][:8]
    if web and len(out) < 4 and len(c) >= 3:
        try:   # the web's suggestions, for a site not listed here
            url = "https://autocomplete.clearbit.com/v1/companies/suggest?query=" + urllib.parse.quote(c)
            for x in json.loads(urllib.request.urlopen(url, timeout=1.5).read())[:5]:
                d = clean(x.get("domain") or "")
                if d and d not in have and all(o["value"] != d for o in out):
                    out.append({"kind": "site", "value": d, "label": d, "title": x.get("name", ""), "count": "web"})
        except Exception:
            pass
    if re.fullmatch(r"[\w.-]+\.[a-z]{2,}(/\S*)?", c) and c not in have and all(o["value"] != c for o in out):
        out.append({"kind": "site", "value": c, "label": c, "title": "", "count": ""})   # as typed, last
    return out
