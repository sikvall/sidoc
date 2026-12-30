#!/usr/bin/env python3
"""Convert Presentation MathML into LaTeX math syntax."""

from __future__ import annotations

import re
import sys
from typing import List
from lxml import etree

UNICODE_TO_TEX = {
    # Greek lowercase
    "\u03b1": r"\alpha",
    "\u03b2": r"\beta",
    "\u03b3": r"\gamma",
    "\u03b4": r"\delta",
    "\u03b5": r"\varepsilon",
    "\u03f5": r"\epsilon",
    "\u03b6": r"\zeta",
    "\u03b7": r"\eta",
    "\u03b8": r"\theta",
    "\u03d1": r"\vartheta",
    "\u03b9": r"\iota",
    "\u03ba": r"\kappa",
    "\u03bb": r"\lambda",
    "\u03bc": r"\mu",
    "\u03bd": r"\nu",
    "\u03be": r"\xi",
    "\u03c0": r"\pi",
    "\u03d6": r"\varpi",
    "\u03c1": r"\rho",
    "\u03f1": r"\varrho",
    "\u03c3": r"\sigma",
    "\u03c2": r"\varsigma",
    "\u03c4": r"\tau",
    "\u03c5": r"\upsilon",
    "\u03c6": r"\varphi",
    "\u03d5": r"\phi",
    "\u03c7": r"\chi",
    "\u03c8": r"\psi",
    "\u03c9": r"\omega",
    # Greek uppercase
    "\u0393": r"\Gamma",
    "\u0394": r"\Delta",
    "\u0398": r"\Theta",
    "\u039b": r"\Lambda",
    "\u039e": r"\Xi",
    "\u03a0": r"\Pi",
    "\u03a3": r"\Sigma",
    "\u03a5": r"\Upsilon",
    "\u03a6": r"\Phi",
    "\u03a8": r"\Psi",
    "\u03a9": r"\Omega",
    # Operators & relations
    "\u00b1": r"\pm",
    "\u2213": r"\mp",
    "\u00d7": r"\times",
    "\u00f7": r"\div",
    "\u00b7": r"\cdot",
    "\u22c5": r"\cdot",
    "\u2212": "-",
    "\u2260": r"\neq",
    "\u2264": r"\leq",
    "\u2265": r"\geq",
    "\u2248": r"\approx",
    "\u2261": r"\equiv",
    "\u223c": r"\sim",
    "\u2243": r"\simeq",
    "\u2245": r"\cong",
    "\u221d": r"\propto",
    "\u2208": r"\in",
    "\u2209": r"\notin",
    "\u2282": r"\subset",
    "\u2283": r"\supset",
    "\u2286": r"\subseteq",
    "\u2287": r"\supseteq",
    "\u222a": r"\cup",
    "\u2229": r"\cap",
    "\u2205": r"\emptyset",
    "\u2200": r"\forall",
    "\u2203": r"\exists",
    "\u00ac": r"\neg",
    "\u2227": r"\land",
    "\u2228": r"\lor",
    "\u21d0": r"\Leftarrow",
    "\u21d2": r"\Rightarrow",
    "\u21d4": r"\Leftrightarrow",
    "\u2192": r"\rightarrow",
    "\u2190": r"\leftarrow",
    "\u2194": r"\leftrightarrow",
    "\u2191": r"\uparrow",
    "\u2193": r"\downarrow",
    "\u21a9": r"\hookleftarrow",
    "\u21a6": r"\mapsto",
    "\u221e": r"\infty",
    "\u2202": r"\partial",
    "\u2207": r"\nabla",
    "\u2211": r"\sum",
    "\u220f": r"\prod",
    "\u222b": r"\int",
    "\u222c": r"\iint",
    "\u222d": r"\iiint",
    "\u222e": r"\oint",
    "\u2026": r"\ldots",
    "\u22ef": r"\cdots",
    "\u22ee": r"\vdots",
    "\u22f1": r"\ddots",
    "\u22a5": r"\perp",
    "\u2225": r"\parallel",
    "\u2220": r"\angle",
    "\u00b0": r"^\circ",
    "\u2061": "",  # function application (invisible)
    "\u2062": "",  # invisible times
    "\u2063": ",",  # invisible separator
    "\u2064": "",  # invisible plus
    "\u211d": r"\mathbb{R}",
    "\u2102": r"\mathbb{C}",
    "\u2124": r"\mathbb{Z}",
    "\u2115": r"\mathbb{N}",
    "\u211a": r"\mathbb{Q}",
}

KNOWN_FUNCTIONS = {
    "sin", "cos", "tan", "cot", "sec", "csc",
    "arcsin", "arccos", "arctan",
    "sinh", "cosh", "tanh", "coth",
    "log", "ln", "exp", "lim", "limsup", "liminf",
    "max", "min", "sup", "inf", "det", "dim", "gcd", "ker", "Pr", "arg", "deg",
}

ACCENT_OVER = {
    "^": r"\hat",
    "\u005e": r"\hat",
    "\u02c6": r"\hat",
    "~": r"\tilde",
    "\u02dc": r"\tilde",
    "\u00af": r"\overline",
    "\u203e": r"\overline",
    "-": r"\bar",
    "\u2192": r"\vec",
    "\u02d9": r"\dot",
    "\u00a8": r"\ddot",
}

FENCE_TEX = {
    "(": "(",
    ")": ")",
    "[": "[",
    "]": "]",
    "{": r"\{",
    "}": r"\}",
    "|": "|",
    "\u2016": r"\|",
    "\u2308": r"\lceil",
    "\u2309": r"\rceil",
    "\u230a": r"\lfloor",
    "\u230b": r"\rfloor",
    "\u27e8": r"\langle",
    "\u27e9": r"\rangle",
    "": ".",
}


def _local_tag(elem: etree._Element) -> str:
    tag = elem.tag
    if not isinstance(tag, str):
        return ""
    if "}" in tag:
        return tag.split("}", 1)[1]
    return tag


def _map_text(text: str) -> str:
    out: List[str] = []
    for ch in text:
        if ch in UNICODE_TO_TEX:
            mapped = UNICODE_TO_TEX[ch]
            if mapped:
                out.append(mapped + (" " if mapped.startswith("\\") else ""))
        else:
            out.append(ch)
    return "".join(out).strip()


def _escape_text_mode(text: str) -> str:
    repl = {
        "\\": r"\textbackslash{}",
        "{": r"\{",
        "}": r"\}",
        "$": r"\$",
        "&": r"\&",
        "#": r"\#",
        "_": r"\_",
        "%": r"\%",
        "~": r"\textasciitilde{}",
        "^": r"\textasciicircum{}",
    }
    return "".join(repl.get(ch, ch) for ch in text)


def _apply_variant(tex: str, variant: str) -> str:
    if not variant or variant == "italic":
        return tex
    mapping = {
        "normal": r"\mathrm",
        "bold": r"\mathbf",
        "bold-italic": r"\boldsymbol",
        "double-struck": r"\mathbb",
        "script": r"\mathcal",
        "fraktur": r"\mathfrak",
        "sans-serif": r"\mathsf",
        "monospace": r"\mathtt",
    }
    cmd = mapping.get(variant)
    if cmd:
        return f"{cmd}{{{tex}}}"
    return tex


def _convert_elem(elem: etree._Element) -> str:
    tag = _local_tag(elem)
    children = [c for c in elem if isinstance(c.tag, str)]

    if tag in ("math", "mrow", "mstyle", "mpadded", "maction", "merror"):
        content = " ".join(p for p in (_convert_elem(c) for c in children) if p)
        variant = elem.get("mathvariant", "")
        if tag == "mstyle" and variant:
            return _apply_variant(content, variant)
        return content

    if tag == "semantics":
        # Prefer TeX annotation if present, otherwise first presentation child
        for c in children:
            if _local_tag(c) == "annotation":
                enc = (c.get("encoding") or "").lower()
                if "tex" in enc and c.text and c.text.strip():
                    return c.text.strip()
        if children:
            return _convert_elem(children[0])
        return ""

    if tag == "mi":
        raw = (elem.text or "").strip()
        if not raw:
            return ""
        if raw in KNOWN_FUNCTIONS:
            return "\\" + raw
        mapped = _map_text(raw)
        variant = elem.get("mathvariant", "")
        if variant:
            return _apply_variant(mapped, variant)
        if len(raw) > 1 and raw.isalpha() and not mapped.startswith("\\"):
            return rf"\mathrm{{{mapped}}}"
        return mapped

    if tag == "mn":
        return _map_text((elem.text or "").strip())

    if tag == "mo":
        raw = (elem.text or "").strip()
        if not raw:
            return ""
        if raw in ("{", "}"):
            return "\\" + raw
        return _map_text(raw)

    if tag == "mtext":
        raw = elem.text or ""
        return rf"\text{{{_escape_text_mode(raw)}}}"

    if tag == "mspace":
        return r"\,"

    if tag == "mphantom":
        inner = " ".join(_convert_elem(c) for c in children)
        return rf"\phantom{{{inner}}}"

    if tag == "mfrac":
        if len(children) >= 2:
            num = _convert_elem(children[0])
            den = _convert_elem(children[1])
            if elem.get("linethickness") == "0":
                return rf"\binom{{{num}}}{{{den}}}"
            return rf"\frac{{{num}}}{{{den}}}"
        return ""

    if tag == "msqrt":
        inner = " ".join(_convert_elem(c) for c in children)
        return rf"\sqrt{{{inner}}}"

    if tag == "mroot":
        if len(children) >= 2:
            base = _convert_elem(children[0])
            idx = _convert_elem(children[1])
            return rf"\sqrt[{idx}]{{{base}}}"
        return ""

    if tag == "msup":
        if len(children) >= 2:
            base = _convert_elem(children[0])
            sup = _convert_elem(children[1])
            return f"{{{base}}}^{{{sup}}}"
        return ""

    if tag == "msub":
        if len(children) >= 2:
            base = _convert_elem(children[0])
            sub = _convert_elem(children[1])
            return f"{{{base}}}_{{{sub}}}"
        return ""

    if tag == "msubsup":
        if len(children) >= 3:
            base = _convert_elem(children[0])
            sub = _convert_elem(children[1])
            sup = _convert_elem(children[2])
            return f"{{{base}}}_{{{sub}}}^{{{sup}}}"
        return ""

    if tag == "munder":
        if len(children) >= 2:
            base = _convert_elem(children[0])
            under = _convert_elem(children[1])
            if any(op in base for op in (r"\sum", r"\prod", r"\int", r"\lim")):
                return f"{base}_{{{under}}}"
            return rf"\underset{{{under}}}{{{base}}}"
        return ""

    if tag == "mover":
        if len(children) >= 2:
            base = _convert_elem(children[0])
            over_raw = (children[1].text or "").strip()
            if over_raw in ACCENT_OVER:
                return f"{ACCENT_OVER[over_raw]}{{{base}}}"
            over = _convert_elem(children[1])
            if any(op in base for op in (r"\sum", r"\prod", r"\int")):
                return f"{base}^{{{over}}}"
            return rf"\overset{{{over}}}{{{base}}}"
        return ""

    if tag == "munderover":
        if len(children) >= 3:
            base = _convert_elem(children[0])
            under = _convert_elem(children[1])
            over = _convert_elem(children[2])
            return f"{base}_{{{under}}}^{{{over}}}"
        return ""

    if tag == "mfenced":
        open_d = FENCE_TEX.get(elem.get("open", "("), elem.get("open", "("))
        close_d = FENCE_TEX.get(elem.get("close", ")"), elem.get("close", ")"))
        seps = elem.get("separators", ",")
        parts: List[str] = []
        for idx, c in enumerate(children):
            parts.append(_convert_elem(c))
            if idx < len(children) - 1 and seps:
                sep_ch = seps[min(idx, len(seps) - 1)]
                parts.append(sep_ch)
        return rf"\left{open_d} {' '.join(parts)} \right{close_d}"

    if tag == "mtable":
        rows: List[str] = []
        for c in children:
            if _local_tag(c) == "mtr":
                cells = [
                    _convert_elem(td)
                    for td in c
                    if isinstance(td.tag, str) and _local_tag(td) == "mtd"
                ]
                rows.append(" & ".join(cells))
        body = r" \\ ".join(rows)
        return rf"\begin{{matrix}} {body} \end{{matrix}}"

    if tag == "mmultiscripts":
        if not children:
            return ""
        base = _convert_elem(children[0])
        rest = children[1:]
        post_sub, post_sup, pre_sub, pre_sup = [], [], [], []
        in_pre = False
        i = 0
        while i < len(rest):
            if _local_tag(rest[i]) == "mprescripts":
                in_pre = True
                i += 1
                continue
            sub_s = _convert_elem(rest[i]) if _local_tag(rest[i]) != "none" else ""
            sup_s = (
                _convert_elem(rest[i + 1])
                if i + 1 < len(rest) and _local_tag(rest[i + 1]) != "none"
                else ""
            )
            if in_pre:
                if sub_s:
                    pre_sub.append(sub_s)
                if sup_s:
                    pre_sup.append(sup_s)
            else:
                if sub_s:
                    post_sub.append(sub_s)
                if sup_s:
                    post_sup.append(sup_s)
            i += 2
        prefix = ""
        if pre_sub or pre_sup:
            prefix = f"{{}}_{{{' '.join(pre_sub)}}}^{{{' '.join(pre_sup)}}}"
        suffix = ""
        if post_sub:
            suffix += f"_{{{' '.join(post_sub)}}}"
        if post_sup:
            suffix += f"^{{{' '.join(post_sup)}}}"
        return f"{prefix}{{{base}}}{suffix}"

    # Fallback: recurse into children or map text
    if children:
        return " ".join(p for p in (_convert_elem(c) for c in children) if p)
    return _map_text((elem.text or "").strip())


def mathml_to_tex(mathml_str: str) -> str:
    """Parse a MathML XML fragment and return a LaTeX math expression."""
    cleaned = mathml_str.strip()
    if not cleaned:
        return ""
    parser = etree.XMLParser(recover=True, resolve_entities=False)
    root = etree.fromstring(cleaned.encode("utf-8"), parser=parser)
    if root is None:
        raise ValueError("Could not parse MathML fragment")
    tex = _convert_elem(root)
    return re.sub(r"\s+", " ", tex).strip()


def main() -> int:
    data = sys.stdin.read()
    try:
        sys.stdout.write(mathml_to_tex(data))
        return 0
    except Exception as exc:
        sys.stderr.write(f"mathml2tex error: {exc}\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
