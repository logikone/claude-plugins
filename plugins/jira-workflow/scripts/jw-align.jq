# jw-align.jq — the hierarchy alignment check. Run it through jw-align.sh.
#
# The report is a pure function of the input, $cfg (the resolved hierarchy
# settings), and $today. Nothing here reads a clock, a file, or the network.
#
# jq 1.6 built-ins only. Always write else. The development machine runs a
# newer jq, so the tests also run under a real 1.6.
#
# Variables from the command line: $cfg, $today, $mode.

# Jira fixes the Epic level. This is the one level number the program names.
def EPIC_LEVEL: 1;

def die($m): error("jw-align: " + $m);
def isobj: type == "object";

# The keys that each kind of entry must carry. A value may be null.
def PILE_REQ: ["status", "issuetype", "priority", "labels", "parent", "duedate", "issuelinks"];
def ANCESTOR_REQ: ["status", "issuetype", "priority", "parent", "duedate", "description", "updated"];
def NESTED_REQ: ["issuetype", "status", "priority"];

# The JSON types that a key may hold when it is present. The skill re-types the
# projection, and a flattened value, such as a bare status name, would otherwise
# change a verdict or drop a hard signal with exit 0.
def TYPE_RULES: [
  {f: "labels", ok: ["null", "array"], say: "null or an array"},
  {f: "issuelinks", ok: ["null", "array"], say: "null or an array"},
  {f: "status", ok: ["null", "object"], say: "null or an object"},
  {f: "issuetype", ok: ["null", "object"], say: "null or an object"},
  {f: "priority", ok: ["null", "object", "string"], say: "null, an object, or a string"},
  {f: "duedate", ok: ["null", "string"], say: "null or a string"}
];

def VERDICTS: ["aligned", "anchor", "external", "intake", "orphan", "partial", "stale"];
def FLAGS: [
  "ancestor_card_incomplete", "ancestor_has_out_of_scope_text", "ancestor_not_started",
  "ancestor_overdue", "chain_leaves_project", "fit_reviewed", "skips_level"
];

# --- Normalizers -------------------------------------------------------------

# A hierarchy level as a whole number, from a number or a numeric string. Else
# null. Arithmetic builds a new number, so a level that Jira writes as 1.0 prints
# as 1 on every jq. A newer jq would keep the literal if it passed through.
def lvl:
  if type == "number" then (if . == floor then floor else null end)
  elif type == "string" and test("^-?[0-9]+$") then tonumber
  else null end;

def tname: if isobj then (.name // null) else null end;

# The level of an issue type. The first step that works wins: the level on the
# issue type, the level that $tmap gives for its name, then EPIC_LEVEL for a type
# named Epic. When none works, the run stops. A dropped level must never turn a
# container into a level-0 issue in silence.
def level($key; $it; $tmap):
  (if ($it | isobj) then $it else {} end) as $o
  | ($o.hierarchyLevel | lvl) as $own
  | ($o.name // null) as $name
  | if $own != null then $own
    elif ($name | type) == "string" and ($tmap | has($name)) then $tmap[$name]
    elif $name == "Epic" then EPIC_LEVEL
    else die("\($key): no hierarchy level for type \($name | tojson)") end;

# A status as new, indeterminate, done, or null. The category key wins, then the
# category name, then a status named Done.
def cat:
  if isobj | not then null
  else
    (.statusCategory // null) as $c
    | (if ($c | isobj) then
         (($c.key // "") | ascii_downcase) as $k
         | if $k == "new" or $k == "indeterminate" or $k == "done" then $k
           else (($c.name // "") | ascii_downcase
                 | if . == "to do" then "new"
                   elif . == "in progress" then "indeterminate"
                   elif . == "done" then "done"
                   else null end)
           end
       else null end) as $fromcat
    | if $fromcat != null then $fromcat
      elif ((.name // "") | ascii_downcase) == "done" then "done"
      else null end
  end;

# A priority as a name or null.
def pname:
  if isobj then (.name // null)
  elif type == "string" then .
  else null end;

# A number from digits that may carry leading zeros. Some jq versions read
# "08" as a bad number, so strip the zeros first.
def num: sub("^0+(?=[0-9])"; "") | tonumber;

def leap($y): ($y % 4 == 0 and $y % 100 != 0) or $y % 400 == 0;
def dim($y; $m):
  if $m == 2 then (if leap($y) then 29 else 28 end)
  elif ($m | IN(4, 6, 9, 11)) then 30
  else 31 end;

# A valid due date: the pattern, and a day that the month has. An invalid one
# counts as no date.
def vdate:
  type == "string"
  and test("^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$")
  and ((.[8:10] | num) <= dim((.[0:4] | num); (.[5:7] | num)));

# --- Cards -------------------------------------------------------------------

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
def SECTION_KEYS: ["purpose", "kpis", "in_scope", "out_of_scope", "decisions", "ends_when"];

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
  "ends when": "ends_when", "definition of done": "ends_when", "exit criteria": "ends_when"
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

# A container is a chain entry from the project at EPIC_LEVEL or above. Only a
# container has a card.
def is_container: (.external != true) and .level >= EPIC_LEVEL;

# The card of one ancestor: its fields, the section texts it holds, and the
# required sections it lacks, in the canonical order.
def card($a; $ctx):
  ($a.fields.issuetype | tname) as $tn
  | ($ctx.cfg.required_sections // {}) as $rs
  | ((if $tn == null then null else $rs[$tn] end) // $rs["*"] // []) as $req
  | ($a.fields.description | sections) as $sec
  | { type: $tn,
      level: level($a.key; $a.fields.issuetype; $ctx.tmap),
      status: ($a.fields.status | if isobj then (.name // null) else null end),
      status_category: ($a.fields.status | cat),
      priority: ($a.fields.priority | pname),
      updated: ($a.fields.updated // null),
      duedate: ($a.fields.duedate // null),
      sections: $sec,
      missing: [SECTION_KEYS[] | select(. as $k | ($req | any(. == $k)) and ($sec | has($k) | not))] };

# --- Keys --------------------------------------------------------------------

def keyok: type == "string" and test("^[A-Za-z][A-Za-z0-9_]*-[0-9]+$");
# The project is the text before the last hyphen.
def project: sub("-[0-9]+$"; "");
# Print order: project prefix, then the number.
def natural_key: [(.key | project), (.key | sub("^.*-"; "") | tonumber)];

# --- Input shapes --------------------------------------------------------------

# An array, a nodes object, a whole search response, or a metadata response.
def as_list($name):
  if type == "array" then .
  elif isobj and (.nodes | type) == "array" then .nodes
  elif isobj and (.issues | isobj) and (.issues.nodes | type) == "array" then .issues.nodes
  elif isobj and (.issueTypes | type) == "array" then .issueTypes
  else die("\($name) must be an array, a nodes object, or a search response") end;

# One issue entry, checked for its required keys.
def check_entry($required):
  (if isobj then . else die("an entry in issues or ancestors is not an object") end)
  | (if (.key | keyok) then . else die("issue key \(.key | tojson) has no project prefix") end)
  | (if (.fields | isobj) then . else die("\(.key): no fields object") end)
  | .key as $k
  | reduce $required[] as $r (.;
      if (.fields | has($r)) then .
      else die("\($k): missing required key \($r)") end)
  | reduce TYPE_RULES[] as $t (.;
      if (.fields | has($t.f)) then
        (.fields[$t.f] | type) as $ty
        | if ($t.ok | any(. == $ty)) then .
          else die("\($k): \($t.f) must be \($t.say)") end
      else . end)
  | (.fields.parent) as $p
  | if $p == null then .
    elif ($p | isobj | not) or (($p.key | keyok) | not) then
      die("\($k): parent must be null or an object with a key")
    elif ($p.key | project) == ($k | project) then .
    else
      # Only an external parent builds a chain entry from the nested object.
      ($p | if (.fields | isobj) then .fields else . end) as $n
      | reduce NESTED_REQ[] as $r (.;
          if ($n | has($r)) then .
          else die("\($k): parent \($p.key) lacks required key \($r)") end)
    end;

# --- Chains ------------------------------------------------------------------

# A chain entry from a full issue found in ancestors or issues.
def link($e; $tmap):
  { key: $e.key,
    summary: ($e.fields.summary // null),
    type: ($e.fields.issuetype | tname),
    level: level($e.key; $e.fields.issuetype; $tmap),
    status_category: ($e.fields.status | cat),
    priority: ($e.fields.priority | pname) };

# A chain entry from the nested parent object of another project.
def ext_link($p; $tmap):
  ($p | if (.fields | isobj) then .fields else . end) as $f
  | { key: $p.key,
      summary: ($f.summary // null),
      type: ($f.issuetype | tname),
      level: level($p.key; $f.issuetype; $tmap),
      status_category: ($f.status | cat),
      priority: ($f.priority | pname),
      external: true };

# The chain of one issue, nearest parent first. It stops at a null parent, at a
# parent in another project, or at a parent that no input holds. $ctx carries the
# lookups A (ancestors by key), I (issues by key), and tmap. The result holds the
# chain and the keys the caller must fetch: a parent that no input holds, and a
# container that only issues holds, because only ancestors carry a description.
def walk_up($e; $ctx):
  { cur: $e, seen: [$e.key], chain: [], missing: [], go: true }
  | until(.go | not;
      (.cur.fields.parent) as $p
      | if $p == null then .go = false
        elif ($p.key | project) != (.cur.key | project) then
          .chain += [ext_link($p; $ctx.tmap)] | .go = false
        elif (.seen | index($p.key)) != null then
          die("\($e.key): the parent chain loops at \($p.key)")
        else
          ($ctx.A[$p.key] // null) as $a
          | (if $a != null then $a else ($ctx.I[$p.key] // null) end) as $f
          | if $f == null then .missing += [$p.key] | .go = false
            else
              link($f; $ctx.tmap) as $l
              | .chain += [$l]
              | .seen += [$p.key]
              | (if ($a == null) and ($l.level >= EPIC_LEVEL)
                 then .missing += [$p.key] else . end)
              | .cur = $f
            end
        end);

# --- Dates -------------------------------------------------------------------

# The day number of a valid YYYY-MM-DD date, by integer arithmetic. The C library
# date functions differ between machines, so the program does not use them.
def days:
  (.[0:4] | num) as $Y
  | (.[5:7] | num) as $M
  | (.[8:10] | num) as $D
  | (if $M <= 2 then $Y - 1 else $Y end) as $y
  | (($y / 400) | floor) as $era
  | ($y - $era * 400) as $yoe
  | (((153 * (if $M > 2 then $M - 3 else $M + 9 end) + 2) / 5) | floor) as $mp
  | ($mp + $D - 1) as $doy
  | ($yoe * 365 + (($yoe / 4) | floor) - (($yoe / 100) | floor) + $doy) as $doe
  | $era * 146097 + $doe - 719468;

# --- Hard signals ------------------------------------------------------------

# The facts that put an issue ahead of every issue without one, as strings in a
# fixed order: priority, type, one date signal, then each blocked open issue.
# Today is overdue for nobody. A link counts when it points outward, its phrase is
# in blocks_phrases (case ignored), and the linked issue is not Done.
def hard_signals($e):
  ($cfg.hard_signals // {}) as $hs
  | ($e.fields.priority | pname) as $p
  | ($e.fields.issuetype | tname) as $tn
  | ($e.fields.duedate) as $due
  | ((($e.fields.issuelinks // []) | if type == "array" then . else [] end)) as $links
  | [ (if $p != null and (($hs.priorities // []) | any(. == $p)) then "priority:" + $p else empty end),
      (if $tn != null and (($hs.types // []) | any(. == $tn)) then "type:" + $tn else empty end),
      (if ($due | vdate) then
         (if $due < $today then "overdue:" + $due
          elif (($due | days) - ($today | days)) <= ($hs.due_soon_days // 7) then "due_soon:" + $due
          else empty end)
       else empty end),
      ([ $links[]
         | select(isobj and (.outwardIssue | isobj) and (.type | isobj))
         | select((.outwardIssue.key | type) == "string")
         | (.type.outward | if type == "string" then ascii_downcase else "" end) as $ph
         | select(($hs.blocks_phrases // []) | any(ascii_downcase == $ph))
         | select((.outwardIssue.fields.status | cat) != "done")
         | .outwardIssue.key ]
       | unique | .[] | "blocks:" + .) ];

# The fields that an issue in the pile and its entry in ancestors must agree on.
# Both come from separate fetches, so this compares what the check reads and
# nothing that one projection carries and the other does not.
def shared:
  { category: (.fields.status | cat),
    type: (.fields.issuetype | tname),
    priority: (.fields.priority | pname),
    parent: (.fields.parent | if . == null then null else .key end) };

# --- One issue ---------------------------------------------------------------

def analyze($e; $ctx):
  walk_up($e; $ctx) as $w
  | $w.chain as $chain
  | ($chain | last // null) as $top
  | ($e.fields.issuetype | tname) as $tn
  | level($e.key; $e.fields.issuetype; $ctx.tmap) as $own
  | ($e.fields.status | cat) as $ocat
  | ($top.level) as $top_level
  | (if $tn != null and ($ctx.cfg.intake_types | any(. == $tn)) then "intake"
     elif $own >= $ctx.anchor_level then "anchor"
     elif ($chain | length) == 0 then "orphan"
     elif $chain[0].external == true then "external"
     elif $ocat != "done" and ($chain | any(.status_category == "done")) then "stale"
     elif $top_level < $ctx.anchor_level then "partial"
     else "aligned" end) as $verdict
  | ([$own] + ($chain | map(.level))) as $levels
  | ([range(1; $levels | length)
      | select($levels[.] - $levels[. - 1] > 1)
      | $chain[. - 1].key]) as $skips
  | (if $ocat == "indeterminate"
     then [$chain[] | select(.status_category == "new") | .key] else [] end) as $notstarted
  | ([$chain[] | select(.external == true) | .key]) as $leaves
  | (if ($chain | length) > 0
        and (($e.fields.labels // []) | if type == "array" then . else [] end
             | any(. == ("fit-ok-" + $chain[0].key)))
     then [$chain[0].key] else [] end) as $reviewed
  | ([ {flag: "ancestor_not_started", keys: $notstarted},
       {flag: "chain_leaves_project", keys: $leaves},
       {flag: "fit_reviewed", keys: $reviewed},
       {flag: "skips_level", keys: $skips} ]
     | map(select(.keys | length > 0))
     | sort_by(.flag)) as $flags
  | { entry: { key: $e.key,
               summary: ($e.fields.summary // null),
               issue_type: $tn,
               priority: ($e.fields.priority | pname),
               parent: ($e.fields.parent | if . == null then null else .key end),
               chain: $chain,
               chain_top_level: $top_level,
               verdict: $verdict,
               flags: $flags,
               hard_signals: hard_signals($e) },
      missing: $w.missing };

# --- Card flags --------------------------------------------------------------

# The flags that read cards. A chain entry from another project has no card, so
# it never raises these. Keys run nearest ancestor first.
def card_flags($e; $cards):
  [$e.chain[] | select(is_container)] as $cs
  | [ {flag: "ancestor_card_incomplete",
       keys: [$cs[] | select(($cards[.key].missing | length) > 0) | .key]},
      {flag: "ancestor_has_out_of_scope_text",
       keys: [$cs[] | select($cards[.key].sections | has("out_of_scope")) | .key]},
      {flag: "ancestor_overdue",
       keys: [$cs[] | select(.status_category != "done"
                             and ($cards[.key].duedate | vdate)
                             and $cards[.key].duedate < $today) | .key]} ]
  | map(select(.keys | length > 0));

# --- Order -------------------------------------------------------------------

def GROUP: {aligned: 0, anchor: 1, partial: 2, stale: 3, external: 4, intake: 5, orphan: 6};

# A priority as a sort token. A name in priority_order gives 1 and its two-digit
# index. A name outside the list gives 2 and the lower-case name, so unlisted
# names sort after the listed ones. No priority gives 2 alone.
def prio_token($name):
  if $name == null then "2"
  else
    (($cfg.priority_order | index($name)) as $i
     | if $i != null then "1" + ($i | tostring | if length < 2 then "0" + . else . end)
       else "2" + ($name | ascii_downcase) end)
  end;

# In progress sorts before to do, and to do before anything else.
def status_token($c):
  if $c == "indeterminate" then "0" elif $c == "new" then "1" else "2" end;

# The sort key depends on one issue and the settings only. Six components join
# with U+0001, which sorts below every printable character, so a shorter name
# sorts before a longer one that starts with it. The issue key is not part of it.
def sort_key($e; $cards):
  ($e.chain | last // null) as $top
  | ([$e.chain[]
      | select(is_container and .status_category != "done")
      | $cards[.key].duedate
      | select(vdate)] | min // "9999-12-31") as $date
  | [ (if ($e.hard_signals | length) > 0 then "0" else "1" end),
      (GROUP[$e.verdict] | tostring),
      (if $top == null then "3" else prio_token($top.priority) end),
      (if $top == null then "3" else status_token($top.status_category) end),
      $date,
      prio_token($e.priority) ]
  | join("\u0001");

# The order is the dense rank of the sort key: equal keys share a number, and no
# number is skipped. The print order is the order, then the key.
def rank_issues:
  (map(.sort_key) | unique) as $keys
  | (reduce range(0; $keys | length) as $i ({}; .[$keys[$i]] = $i + 1)) as $rank
  | map(. + {order: $rank[.sort_key]})
  | sort_by([.order] + natural_key);

# --- Summary and warnings ----------------------------------------------------

def summarize($issues):
  { count_in: ($issues | length),
    verdicts: (reduce VERDICTS[] as $v ({};
                .[$v] = ([$issues[] | select(.verdict == $v)] | length))),
    flags: (reduce FLAGS[] as $f ({};
             .[$f] = ([$issues[] | select(any(.flags[]; .flag == $f))] | length))) };

# More than half of the issues stop below the anchor level: the anchor type is
# probably set too high for this site.
# The types where the chains of the partial issues end, as {type, level, n}. The
# most chains come first. A tie goes to the higher level, then to the name, so
# the text never depends on the order of the input.
def partial_tops($issues):
  [$issues[] | select(.verdict == "partial" and (.chain | length) > 0) | .chain[-1] | {type, level}]
  | group_by([.type, .level])
  | map({type: .[0].type, level: .[0].level, n: length})
  | sort_by([-.n, -.level, .type]);

# One name, "A and B", or "A, B, and C".
def name_list:
  if length < 2 then (.[0] // "")
  elif length == 2 then "\(.[0]) and \(.[1])"
  else (.[:-1] | join(", ")) + ", and " + .[-1] end;

# When more than half the pile is partial, the anchor is probably set too high. The
# text names where those chains end, so the first run shows which type to set.
def warnings($issues):
  if ($issues | length) > 0
     and ([$issues[] | select(.verdict == "partial")] | length) * 2 > ($issues | length)
  then
    partial_tops($issues) as $tops
    | if ($tops | length) == 0
      then ["Most chains stop below the anchor level. Check `hierarchy.anchor_type`."]
      else
        ($tops | map("\(.type) (\(.n) \(if .n == 1 then "issue" else "issues" end))") | name_list) as $where
        | ["Most chains stop below the anchor level. The chains of those issues end at \($where). Set `hierarchy.anchor_type` to \(if ($tops | length) == 1 then "that type" else "one of these types" end)."]
      end
  else [] end;

# --- check -------------------------------------------------------------------

def check_main:
  (if length == 1 and (.[0] | isobj) then .[0]
   else die("the input must be one JSON object") end) as $in
  | (["issues", "ancestors", "types"] | map(. as $k | select($in | has($k) | not))) as $absent
  | (if ($absent | length) > 0 then die("the input has no \($absent[0]) key") else . end)
  | ($in.types | as_list("types")) as $tlist
  | (if ($tlist | length) == 0 then die("types is empty") else . end)
  | ($tlist
     | map(if isobj and (.name | type) == "string" and ((.hierarchyLevel | lvl) != null)
           then {key: .name, value: (.hierarchyLevel | lvl)}
           else die("every entry in types needs a name and a hierarchyLevel") end)
     | from_entries) as $tmap
  | ($cfg.anchor_type) as $at
  | (if $at == null then ($tmap | [.[]] | max)
     elif ($at | type) == "string" and ($tmap | has($at)) then $tmap[$at]
     else die("hierarchy.anchor_type \($at | tojson) names no issue type in types") end) as $anchor
  | ($in.issues | as_list("issues") | map(check_entry(PILE_REQ))) as $issues
  | ($in.ancestors | as_list("ancestors") | map(check_entry(ANCESTOR_REQ))) as $ancestors
  | (($issues | map(.key) | group_by(.) | map(select(length > 1)) | .[0][0]) as $dup
     | if $dup != null then die("duplicate key \($dup) in issues") else . end)
  | (($ancestors | map(.key) | group_by(.) | map(select(length > 1)) | .[0][0]) as $adup
     | if $adup != null then die("duplicate key \($adup) in ancestors") else . end)
  | { A: (INDEX($ancestors[]; .key)),
      I: (INDEX($issues[]; .key)),
      tmap: $tmap,
      anchor_level: $anchor,
      cfg: $cfg } as $ctx
  | ($issues | map(analyze(.; $ctx))) as $res
  | ($res | map(.missing) | add // [] | unique) as $missing
  | ([$issues[] | . as $i | ($ctx.A[$i.key] // null) as $a
      | select($a != null and ($a | shared) != ($i | shared))
      | $i.key] | unique) as $disagree
  | if ($disagree | length) > 0 then {error: "conflicting_issues", keys: $disagree}
    elif ($missing | length) > 0 then {error: "missing_ancestors", keys: $missing}
    else
      ($res | map(.entry)) as $base
      | ([$base[].chain[] | select(is_container) | .key] | unique) as $ckeys
      | (reduce $ckeys[] as $k ({}; .[$k] = card($ctx.A[$k]; $ctx))) as $cards
      | ($base
         | map(. + {flags: ((.flags + card_flags(.; $cards)) | sort_by(.flag))})
         | map(. + {sort_key: sort_key(.; $cards)})
         | rank_issues) as $entries
      | { meta: { today: $today,
                  applies: ($tmap | [.[]] | any(. > EPIC_LEVEL)),
                  anchor_type: $at,
                  anchor_level: $anchor,
                  hierarchy: $cfg },
          issues: $entries,
          cards: $cards,
          summary: summarize($entries),
          warnings: warnings($entries) }
    end;

# --- merge -------------------------------------------------------------------

# The union of the reports of several check runs, ranked again. The input is the
# array of reports. Each must carry the same meta, so the chunks ran against the
# same ancestors, types, settings, and date. Entries for one key must match,
# ignoring order, because order depends on the whole pile. Cards and the order,
# the summary, and the warnings come from the union, so the result equals the
# report of one check over the whole pile.
def merge_main:
  (if length == 0 then die("merge needs at least one report") else . end) as $reports
  | (if ($reports | all(isobj and (.meta | isobj) and (.issues | type) == "array"
                        and (.cards | isobj) and (.summary | isobj)))
     then . else die("an input is not a check report") end)
  | ($reports[0].meta) as $m0
  | ([$reports[1:][] as $r
      | ([($m0 | keys[]), ($r.meta | keys[])] | unique)[]
      | . as $k
      | select($m0[$k] != $r.meta[$k])] | .[0]) as $diff
  | (if $diff != null then die("the reports differ in meta.\($diff)") else . end)
  | ($reports | map(.issues[]) | group_by(.key)) as $groups
  | ($reports | map(.cards | to_entries[]) | group_by(.key)) as $cardgroups
  | ([$groups[] | select((map(del(.order)) | unique | length) > 1) | .[0].key] | unique) as $iconf
  | ([$cardgroups[] | select((map(.value) | unique | length) > 1) | .[0].key] | unique) as $cconf
  | if ($iconf | length) > 0 then {error: "conflicting_issues", keys: $iconf}
    elif ($cconf | length) > 0 then {error: "conflicting_cards", keys: $cconf}
    else
      ($groups | map(.[0] | del(.order)) | rank_issues) as $entries
      | (reduce ($cardgroups[] | .[0]) as $c ({}; .[$c.key] = $c.value)) as $cards
      | ($expect | to_entries
         | map(.key as $n
               | .value as $want
               | (if $n == "total" then ($entries | length)
                  elif $n == "no_parent" then ([$entries[] | select(.parent == null)] | length)
                  else ($n | ltrimstr("priority:")) as $p
                       | ([$entries[] | select(.priority == $p)] | length) end) as $got
               | select($got != $want)
               | {name: $n, expected: $want, actual: $got})
         | sort_by(.name)) as $mis
      | if ($mis | length) > 0 then {error: "expect_mismatch", mismatches: $mis}
        else { meta: $m0,
               issues: $entries,
               cards: $cards,
               summary: summarize($entries),
               warnings: warnings($entries) }
        end
    end;

# --- prepare -----------------------------------------------------------------

# The input is an array of {kind, data}, one per JSON value in the saved files:
# kind is types, pile, or ancestors. The result is the input of check.
#
# A response from a search that names its fields leaves out a null or empty
# one, so a wrapped response gets these defaults for a key that is absent. A
# bare array is the caller's own projection and gets none, so a forgotten key
# still stops check.
def PILE_FILL: {parent: null, labels: [], issuelinks: [], duedate: null, priority: null};
def ANCESTOR_FILL: {parent: null, duedate: null, priority: null, description: null};

# Add the defaults to one issue's fields. An entry that is not an issue stays as
# it is, and check judges it.
def fill($d):
  if isobj and (.fields | isobj) then .fields |= ($d + .) else . end;

# The issues of one saved page.
def page_issues($name; $d):
  . as $raw
  | as_list($name)
  | if ($raw | type) == "array" then . else map(fill($d)) end;

# Keep the first entry for each key. A page can repeat an issue that changed
# while the pages loaded, and the total count still shows a missed one.
def first_of_each:
  reduce .[] as $e ({seen: {}, out: []};
    if ($e | isobj) and (($e.key | type) == "string") then
      if .seen[$e.key] then . else .seen[$e.key] = true | .out += [$e] end
    else .out += [$e] end)
  | .out;

def prepare_main:
  . as $all
  | ([$all[] | select(.kind == "types") | .data]) as $types
  | (if ($types | length) != 1 then die("the types file must hold one JSON value") else . end)
  | ([$all[] | select(.kind == "pile") | .data | page_issues("a pile file"; PILE_FILL)]
     | add // [] | first_of_each) as $issues
  | ([$all[] | select(.kind == "ancestors") | .data | page_issues("an ancestors file"; ANCESTOR_FILL)]
     | add // [] | first_of_each) as $ancestors
  | {issues: $issues, ancestors: $ancestors, types: $types[0]};

if $mode == "check" then check_main
elif $mode == "merge" then merge_main
elif $mode == "prepare" then prepare_main
else die("mode \($mode) is not known")
end
