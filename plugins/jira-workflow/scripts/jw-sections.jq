# jw-sections.jq — the section parser that jw-align.jq and jw-review.jq share.
# Both load it with `include "jw-sections";` and a `-L` path to this directory.
#
# It holds the label table, the accepted headings, and the parser that turns a
# description into its sections. The table in references/hierarchy.md lists the
# same headings. The contract test keeps the two in step.
#
# jq 1.6 built-ins only. Always write else.

# The next three definitions are copied from jw-dor.jq, which this file must
# not edit. Keep them the same.
def strip: sub("^\\s+"; "") | sub("\\s+$"; "");
def unwrap: sub("^[*_]+"; "") | sub("[*_]+$"; "");

# Atlassian Document Format to text, one line per block. Joining every text
# node would fuse a heading with the paragraph after it, and a label counts
# only when it owns its line.
def adf_text:
  if type == "string" then .
  elif type == "array" then map(adf_text) | join("")
  elif type != "object" then ""
  elif .type == "text" then (.text // "")
  elif .type == "hardBreak" then "\n"
  elif .type == "mention" then (.attrs.text // "")
  elif .type == "inlineCard" then (.attrs.url // "")
  else
    (if (.content | type) == "array" then (.content | map(adf_text) | join("")) else "" end)
    + (if (.type // "") | IN("paragraph", "heading", "listItem", "codeBlock", "tableCell", "tableHeader", "rule")
       then "\n" else "" end)
  end;

# The canonical order of the section keys.
def SECTION_KEYS: ["purpose", "kpis", "in_scope", "out_of_scope", "decisions", "ends_when", "admission_test"];

# Each accepted heading, in lower case, and the section key it fills. This is the
# table in references/hierarchy.md. The contract test keeps the two in step.
def ALIAS: {
  "purpose": "purpose", "objective": "purpose", "motivation": "purpose",
  "problem": "purpose", "why": "purpose", "deliverable": "purpose",
  "kpis": "kpis", "success metrics": "kpis", "key outcomes": "kpis", "outcomes": "kpis",
  "scope": "in_scope", "in scope": "in_scope",
  "out of scope": "out_of_scope", "not in scope": "out_of_scope",
  "not doing": "out_of_scope", "non-goals": "out_of_scope",
  "decisions": "decisions", "key decisions": "decisions",
  "ends when": "ends_when", "done when": "ends_when",
  "definition of done": "ends_when", "exit criteria": "ends_when",
  "admission test": "admission_test", "admission rule": "admission_test"
};

# The section key that a line names, or null. A label owns its whole line: in a
# heading, in bold, or plain, with or without a trailing colon.
def label_key:
  ascii_downcase | strip
  | sub("^h[1-6]\\.\\s*"; "") | sub("^#+\\s*"; "")
  | strip | unwrap | strip
  | sub(":\\s*$"; "") | strip | unwrap | strip
  | ALIAS[.];

def blank: test("^\\s*$");
# A markdown heading, or a Jira heading. A bold line is not a heading.
def heading: test("^\\s*#{1,6}(\\s|$)") or test("^\\s*h[1-6]\\.\\s"; "i");

def trim_blank_lines:
  until(length == 0 or (.[0] | blank | not); .[1:])
  | until(length == 0 or (.[-1] | blank | not); .[:-1]);

def desc_text:
  if type == "string" then .
  elif type == "object" or type == "array" then adf_text
  else "" end;

# A section ends at the next heading or the next alias line. An unknown heading
# ends the section and starts a block that the card drops. Two sections with one
# key join in document order, and a section with no text adds nothing.
def sections:
  def close_section:
    if .cur == null then .
    else .out += [{key: .cur, text: (.buf | trim_blank_lines | join("\n"))}] end;
  (desc_text | split("\n") | map(sub("\r$"; ""))) as $lines
  | (reduce $lines[] as $l ({cur: null, buf: [], out: []};
       ($l | label_key) as $k
       | if $k != null then close_section | .cur = $k | .buf = []
         elif ($l | heading) then close_section | .cur = null | .buf = []
         elif .cur != null then .buf += [$l]
         else . end)
     | close_section
     | .out)
  | reduce .[] as $s ({};
      if $s.text == "" then .
      elif has($s.key) then .[$s.key] += "\n" + $s.text
      else .[$s.key] = $s.text end);
