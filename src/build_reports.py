"""Turn the report, the memo and the slides into PDF files with Chrome or Edge.

Usage: python src/build_reports.py
"""
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from markdown_it import MarkdownIt

import config

REPORTS = config.ROOT / "reports"
BROWSERS = ["chrome", "msedge", "chromium", "google-chrome",
            r"C:\Program Files\Google\Chrome\Application\chrome.exe",
            r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"]
STYLE = """
@page { size: A4; margin: %(margin)s }
body { font-family: "Segoe UI", Arial, sans-serif; font-size: %(size)s; line-height: 1.45; color: #1b1b1b; margin: 0 }
h1 { font-size: 1.9em; color: #0c3b7c; margin: 0 0 .5em } h2 { color: #0c3b7c; margin: 1.5em 0 .5em } h3 { margin: 1.3em 0 .4em }
h2, h3 { break-after: avoid } img { display: block; max-width: 100%%; max-height: 7.9cm; margin: .6em auto; break-inside: avoid }
table { border-collapse: collapse; width: 100%%; margin: .8em 0 } tr { break-inside: avoid }
th, td { border: 1px solid #d5dae1; padding: .45em .6em; text-align: left; vertical-align: top } th { background: #eef2f7 }
a { color: #0c3b7c; text-decoration: none } code { font-size: .92em }
"""


def find_browser():
    for name in BROWSERS:
        path = shutil.which(name) or (name if Path(name).exists() else None)
        if path:
            return path
    sys.exit("Chrome or Edge is needed to make the PDFs")


def to_pdf(browser, page, pdf):
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        subprocess.run([browser, "--headless", "--disable-gpu", "--no-pdf-header-footer", f"--user-data-dir={profile}",
                        f"--print-to-pdf={pdf}", page.as_uri()], check=True, capture_output=True, timeout=120)
    print(f"{pdf.name}: {pdf.stat().st_size / 1024:,.0f} KB")


def markdown_to_pdf(browser, name, margin, size):
    text = (REPORTS / f"{name}.md").read_text(encoding="utf-8")
    body = MarkdownIt("commonmark").enable("table").render(text)
    # A link to a file on this PC would not work in a PDF that is sent to someone, so keep only the words
    body = re.sub(r'<a href="(?!https?:)[^"]*">(.*?)</a>', r"\1", body)
    page = REPORTS / f"_{name}.html"
    page.write_text(f'<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>{name}</title><style>'
                    f'{STYLE % {"margin": margin, "size": size}}</style></head><body>{body}</body></html>', encoding="utf-8")
    try:
        to_pdf(browser, page, REPORTS / f"{name}.pdf")
    finally:
        page.unlink()


if __name__ == "__main__":
    found = find_browser()
    markdown_to_pdf(found, "final_report", "1.8cm", "10.5pt")
    markdown_to_pdf(found, "decision_memo", "1.6cm", "10pt")
    to_pdf(found, REPORTS / "summary_slides.html", REPORTS / "summary_slides.pdf")
