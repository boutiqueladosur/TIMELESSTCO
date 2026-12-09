"""Build a scoped audit PDF/ZIP from exact Git blobs after the CI test gate.
No production actions. The package is not a migration or Supabase certification.
"""
import hashlib
import pathlib
import subprocess
import sys
import zipfile
from reportlab.lib.pagesizes import A4, landscape
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas

BASE = "19405476dfb1a6c22c8b63adf1c941f1b693e665"
OUT = pathlib.Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

def git(*args):
    return subprocess.check_output(["git", *args])

commit = git("rev-parse", "HEAD").decode().strip()
run = sys.argv[2]
mode = sys.argv[3] if len(sys.argv)>3 else "H102"
assert mode in ("H102","H103")
phase = "H10.3" if mode=="H103" else "H10.2"
gate = ("B matrix partial; R01-R10, A01-A16, V01-V08 and restart fixtures."
        if mode=="H103" else "T01-T16, C01-C08, phase SQL 01-03, restart, 15 Node mock tests.")
cover = (["R01-R10: 10 groups | A01-A16: 16 groups | V01-V08: 8 groups.",
          "B matrix partial: see AUDIT_REPORT.md and H10_3_TEST_PLAN.md.",
          "Simulated outcomes; 24h grace, permanent closed key and rejection ledger.",
          "No real Auth/Storage proof, external writer drain or physical deletion.",
          "Experimental cut only. H11-H13 and commercial integration remain pending."]
         if mode=="H103" else
         ["T01-T16: 16 groups SQL | C01-C08: 8 concurrent scenarios.",
          "Migrations 01-03, PostgreSQL restart and 15 Node mock tests.",
          "C02: reproduced defect; corrected PZ010 with unchanged state.",
          "Auth/Storage fixtures; H10.3 files included for reference, not certified here.",
          "The H10.2 draft is NOT a deployed migration."])
files = sorted(p for p in git("diff","--name-only","--diff-filter=ACMR",BASE,commit).decode().splitlines()
               if p.startswith("web-v2/") or p in (".github/workflows/web-v2-media.yml", ".github/workflows/web-v2-h102.yml", ".github/workflows/web-v2-h103.yml"))
assert files
items = []
for p in files:
    raw = git("show", f"{commit}:{p}")
    oid = git("rev-parse",f"{commit}:{p}").decode().strip()
    actual = hashlib.sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw).hexdigest()
    assert actual == oid, p
    assert raw.decode("utf-8") is not None
    items.append((p, raw, oid))
manifest = (f"TIMELESS TCO V2 | {phase} PostgreSQL fixture CI\n"
            f"Commit: {commit}\nRun: {run}\nBase: {BASE}\n"
            "Scope: V2 changes only; no root ERP or commercial inherited code.\n"
            f"CI gate: {gate}\n"
            "Real PostgreSQL; Auth/Storage metadata fixtures and browser mocks.\n"
            "No production deployment, actual Storage bytes/API, or real MFA certification.\n"
            "Draft SQL remains reversible; do not run in production.\n\n"
            + "\n".join(f"{oid}  {hashlib.sha256(raw).hexdigest()}  {p}" for p,raw,oid in items)+"\n")
(OUT/"MANIFEST.txt").write_text(manifest,encoding="utf-8")
zip_path=OUT/f"TIMELESS_TCO_V2_{mode}_Fuentes.zip"
with zipfile.ZipFile(zip_path,"w",compression=zipfile.ZIP_DEFLATED) as z:
    for p,raw,_ in items:
        z.writestr(p,raw)
    z.writestr("MANIFEST.txt",manifest.encode())
with zipfile.ZipFile(zip_path) as z:
    for p,raw,_ in items:
        assert z.read(p)==raw,p
    assert z.testzip() is None

font_path="/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
pdfmetrics.registerFont(TTFont("Code",font_path))
pdf_path=OUT/f"TIMELESS_TCO_V2_{mode}_Auditoria.pdf"
pdf=canvas.Canvas(str(pdf_path),pagesize=landscape(A4))
pdf.setTitle(f"TIMELESS TCO V2 - {phase} | Codigo y evidencia")
W,H=landscape(A4)
page=0
def header(title,sub=""):
    global page
    page+=1
    pdf.setFillColorRGB(.09,.12,.18)
    pdf.rect(0,H-60,W,60,fill=1,stroke=0)
    pdf.setFillColorRGB(1,1,1)
    pdf.setFont("Helvetica-Bold",13)
    pdf.drawString(30,H-24,title)
    pdf.setFont("Helvetica",9)
    pdf.drawString(30,H-43,sub)
    pdf.setFillColorRGB(.22,.25,.29)
    pdf.setFont("Helvetica",8)
    pdf.drawString(30,19,f"TIMELESS TCO V2 | {commit[:12]} | CI {run}")
    pdf.drawRightString(W-30,19,f"Pagina {page}")
    pdf.setFillColorRGB(.08,.10,.14)
    return H-79
y=header(f"TIMELESS TCO V2 | Paquete de auditoria {phase}", "Codigo fuente exacto de Git; pruebas con fixtures, no certificacion de produccion")
pdf.setFont("Helvetica",11)
for line in cover:
    pdf.drawString(30,y,line);y-=18
y-=10
pdf.setFont("Helvetica-Bold",11)
pdf.drawString(30,y,"Indice de archivos (Git blob SHA-1)");y-=19
for p,raw,oid in items:
    if y<42:
        pdf.showPage();y=header("Indice de archivos (continuacion)")
    pdf.setFont("Code",8)
    pdf.drawString(30,y,p);y-=11
    pdf.setFont("Code",7)
    pdf.drawString(45,y,oid);y-=14
pdf.showPage()
for p,raw,oid in items:
    y=header(p,f"Git blob: {oid} | SHA-256 en MANIFEST.txt | sangria y continuaciones visuales")
    for lineno,line in enumerate(raw.decode("utf-8").splitlines(),1):
        # Fixed width in points, not an arbitrary character count. All text preserved;
        # tabs expanded visually only. ZIP is the authoritative byte representation.
        rest=line.expandtabs(4)
        first=True
        while first or rest:
            if y<36:
                pdf.showPage();y=header(p+" (continuacion)",f"Git blob: {oid}")
            pdf.setFont("Code",7.3)
            n=0
            while n<len(rest) and pdfmetrics.stringWidth(rest[:n+1],"Code",7.3)<W-100:
                n+=1
            if rest and n==0:
                n=1
            chunk=rest[:n]
            pdf.setFillColorRGB(.4,.43,.48)
            pdf.drawRightString(55,y,str(lineno) if first else "...")
            pdf.setFillColorRGB(.08,.10,.14)
            pdf.drawString(65,y,chunk)
            y-=10
            rest=rest[n:]
            first=False
    pdf.showPage()
pdf.save()
assert pdf_path.stat().st_size>1000
print(f"AUDIT_PACKAGE_VERIFIED: {len(items)} exact blobs, {page} PDF pages, {commit}")
