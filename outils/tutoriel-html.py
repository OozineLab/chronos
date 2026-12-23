"""Convertit TUTORIEL.md en HTML imprimable, que regenerer-docs.ps1 passe en PDF.

    python outils/tutoriel-html.py TUTORIEL.md sortie.html

Outil du poste de travail, pas du serveur : il a besoin du module markdown
(python -m pip install markdown), absent de la bibliotheque standard.
"""
import re
import sys

try:
    import markdown
except ImportError:
    sys.exit("Module markdown absent : python -m pip install markdown")

source, sortie = sys.argv[1], sys.argv[2]
texte = open(source, encoding="utf-8").read()

# L'emoji d'avertissement porte un selecteur de variante (U+FE0F) que les
# polices d'impression n'ont pas : on garde le symbole seul.
texte = texte.replace("\u26a0\ufe0f", "\u26a0")

corps = markdown.markdown(
    texte, extensions=["tables", "fenced_code", "sane_lists", "toc"],
    extension_configs={"toc": {"permalink": False}},
    lazy_ol=False)   # garder la numerotation : la Partie 2 commence au 3

# Encadres d'avertissement : un bloc de citation qui commence par le symbole.
corps = re.sub("<blockquote>\\s*<p>\u26a0",
               '<blockquote class="alerte"><p>\u26a0', corps)

# Un lien relatif (docs/maintenance.md) serait resolu depuis le HTML temporaire :
# le PDF pointerait vers un dossier du poste qui l'a fabrique.
DEPOT = "https://github.com/OozineLab/chronos/blob/main/"
corps = re.sub(r'href="(?!#|[a-z][a-z0-9+.-]*:)', 'href="' + DEPOT, corps)

CSS = """
@page { size: A4; margin: 16mm 15mm 18mm 15mm; }
body { font: 9.5pt/1.5 'DejaVu Sans', 'Segoe UI', Arial, sans-serif; color: #1a1d21; }
h1 { font-size: 17pt; color: #1f3d6b; margin: 0 0 10pt; padding-bottom: 5pt;
     border-bottom: 2px solid #2f5fa8; page-break-before: always; }
h1:first-of-type { page-break-before: avoid; font-size: 22pt; border: none;
     margin-top: 60pt; }
h2 { font-size: 13pt; color: #1f3d6b; margin: 18pt 0 6pt; padding-bottom: 3pt;
     border-bottom: 1px solid #d5dbe5; page-break-after: avoid; }
h3 { font-size: 10.5pt; margin: 12pt 0 4pt; page-break-after: avoid; }
p, li { margin: 0 0 5pt; }
ul, ol { margin: 0 0 6pt; padding-left: 16pt; }
code { font: 8.2pt 'DejaVu Sans Mono', Consolas, monospace; background: #f1f3f7;
       padding: 0 2pt; border-radius: 2pt; }
pre { background: #f5f7fa; border: 1px solid #e2e6ee; border-left: 3px solid #2f5fa8;
      padding: 6pt 8pt; margin: 4pt 0 8pt; white-space: pre-wrap;
      word-wrap: break-word; page-break-inside: avoid; }
pre code { background: none; padding: 0; font-size: 7.8pt; line-height: 1.35; }
table { border-collapse: collapse; width: 100%; margin: 4pt 0 10pt; font-size: 8.3pt;
        page-break-inside: auto; }
th { background: #eef2f8; color: #1f3d6b; text-align: left; font-weight: bold; }
th, td { border: 1px solid #d5dbe5; padding: 3pt 5pt; vertical-align: top;
         word-wrap: break-word; }
tr { page-break-inside: avoid; }
thead { display: table-header-group; }
blockquote { margin: 6pt 0 10pt; padding: 6pt 10pt; background: #f3f6fb;
             border-left: 3px solid #2f5fa8; page-break-inside: avoid; }
blockquote.alerte { background: #fdf3f2; border-left-color: #c62828; }
blockquote p:last-child { margin-bottom: 0; }
hr { border: none; border-top: 1px solid #d5dbe5; margin: 12pt 0; }
strong { color: #111; }
"""

html = f"""<!doctype html><html lang="fr"><head><meta charset="utf-8">
<title>Chronos - guide d'installation et d'exploitation</title>
<style>{CSS}</style></head><body>{corps}</body></html>"""
open(sortie, "w", encoding="utf-8").write(html)
print("  HTML ecrit : %s" % sortie)
