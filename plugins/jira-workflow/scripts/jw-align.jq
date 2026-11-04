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

def VERDICTS: ["aligned", "anchor", "external", "intake", "orphan", "partial", "stale"];
def FLAGS: [
  "ancestor_card_incomplete", "ancestor_has_out_of_scope_text", "ancestor_not_started",
  "ancestor_overdue", "chain_leaves_project", "fit_reviewed", "skips_level"
];

# --- Normalizers -------------------------------------------------------------

# A hierarchy level as a number, from a number or a numeric string. Else null.
def lvl:
  if type == "number" then .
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
               hard_signals: [] },
      missing: $w.missing };

# --- Summary and warnings ----------------------------------------------------

def summarize($issues):
  { count_in: ($issues | length),
    verdicts: (reduce VERDICTS[] as $v ({};
                .[$v] = ([$issues[] | select(.verdict == $v)] | length))),
    flags: (reduce FLAGS[] as $f ({};
             .[$f] = ([$issues[] | select(any(.flags[]; .flag == $f))] | length))) };

# More than half of the issues stop below the anchor level: the anchor type is
# probably set too high for this site.
def warnings($issues):
  if ($issues | length) > 0
     and ([$issues[] | select(.verdict == "partial")] | length) * 2 > ($issues | length)
  then ["Most chains stop below the anchor level. Check `hierarchy.anchor_type`."]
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
  | { A: (INDEX($ancestors[]; .key)),
      I: (INDEX($issues[]; .key)),
      tmap: $tmap,
      anchor_level: $anchor,
      cfg: $cfg } as $ctx
  | ($issues | map(analyze(.; $ctx))) as $res
  | ($res | map(.missing) | add // [] | unique) as $missing
  | if ($missing | length) > 0 then {error: "missing_ancestors", keys: $missing}
    else
      ($res | map(.entry) | sort_by(natural_key)) as $entries
      | { meta: { today: $today,
                  applies: ($tmap | [.[]] | any(. > EPIC_LEVEL)),
                  anchor_type: $at,
                  anchor_level: $anchor,
                  hierarchy: $cfg },
          issues: $entries,
          cards: {},
          summary: summarize($entries),
          warnings: warnings($entries) }
    end;

if $mode == "check" then check_main
else die("mode \($mode) is not implemented")
end
