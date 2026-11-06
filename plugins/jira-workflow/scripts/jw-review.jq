# jw-review.jq — the hierarchy review. Run it through jw-review.sh.
#
# The report is a pure function of the input, $cfg (the resolved hierarchy
# settings), and the date. Nothing here reads a clock, a file, or the network.
#
# jq 1.6 built-ins only. Always write else. The development machine runs a newer
# jq, so the tests also run under a real 1.6.
#
# Variables from the command line: $cfg, $project, $mode, $today, $expect. The input is a list of
# {kind, data} values, one for each file that jw-review.sh read.

# The section parser is shared with jw-align.jq. jw-review.sh passes -L for it.
include "jw-sections";

# Jira fixes the Epic level. This is the one level number the program names.
def EPIC_LEVEL: 1;

# The page size of every search, and the number of container keys in one probe
# query. jw-review.sh holds the same page size for its page bound.
def PAGE_SIZE: 50;
def PROBE_CHUNK: 100;

def die($m): error("jw-review: " + $m);
def isobj: type == "object";

# A hierarchy level as a whole number, from a number or a numeric string. Else
# null. This is the same rule as lvl in jw-align.jq.
def lvl:
  if type == "number" then (if . == floor then floor else null end)
  elif type == "string" and test("^-?[0-9]+$") then tonumber
  else null end;

# --- Fetch plan ----------------------------------------------------------------

# A JQL string literal: double quotes around the text, with a backslash and a quote
# escaped.
def jstr: "\"" + (split("\\") | join("\\\\") | split("\"") | join("\\\"")) + "\"";

def list_of: map(jstr) | join(", ");

# One query as its two lines. The count line comes first, because its answer sets
# the page bound for the pages line.
def both($name; $jql; $fields):
  ({name: $name, tool: "searchJiraIssuesUsingJql", jql: $jql, fields: $fields, maxResults: PAGE_SIZE}) as $base
  | ($base + {kind: "count", save: "\($name)-count.json", searchResultMode: "count"}),
    ($base + {kind: "pages", save: "\($name)-{page}.json"});

def CONTAINER_FIELDS:
  ["summary", "status", "issuetype", "parent", "labels", "priority", "assignee", "description", "created", "updated"];
def CHILD_FIELDS: ["summary", "status", "issuetype", "parent", "labels", "created", "updated"];
def LINK_FIELDS: ["parent", "updated"];

# The types as a list: an array, or the issueTypes object of the metadata call.
def type_list:
  if type == "array" then .
  elif isobj and (.issueTypes | type) == "array" then .issueTypes
  else die("types must be an array or an issueTypes object") end;

def queries_main:
  (map(select(.kind == "types")) | .[0].data | type_list
   | map(if isobj and (.name | type) == "string" and ((.hierarchyLevel | lvl) != null)
         then {name: .name, level: (.hierarchyLevel | lvl)}
         else die("every entry in types needs a name and a hierarchyLevel") end)) as $types
  | if ($types | map(select(.level > EPIC_LEVEL)) | length) == 0 then {applies: false}
    else
      ($types | map(select(.level >= EPIC_LEVEL)) | sort_by([.level, .name]) | map(.name) | list_of) as $containers
      | "project = \($project | jstr)" as $scope
      | $cfg.review.stale_days as $stale
      | both("containers";
             "\($scope) AND issuetype in (\($containers)) AND statusCategory != Done ORDER BY key ASC";
             CONTAINER_FIELDS),
        both("children";
             "\($scope) AND issuetype not in (\($containers)) AND statusCategory != Done ORDER BY key ASC";
             CHILD_FIELDS),
        both("recent-closed";
             "\($scope) AND issuetype not in (\($containers)) AND statusCategory = Done AND resolved >= -\($stale)d AND parent is not EMPTY ORDER BY key ASC";
             LINK_FIELDS)
    end;

# --- Probe -------------------------------------------------------------------------

# The key of an issue's parent, or null.
def parent_key: (.fields.parent? // null) | if isobj then .key else null end;

# Sort keys by project prefix, then by number.
def natural_sort:
  sort_by([(sub("-[0-9]+$"; "")), (sub("^.*-"; "") | tonumber)]);

def probe_main:
  (map(select(.kind == "prepared")) | .[0].data) as $p
  | (if ($p | isobj) and ($p.containers | type) == "array" and ($p.children | type) == "array"
     then $p
     else die("the prepared input needs a containers array and a children array") end) as $in
  | (reduce (($in.containers + $in.children)[] | parent_key | select(. != null)) as $k ({}; .[$k] = true)) as $has_open_child
  | [$in.containers[].key | select($has_open_child[.] | not)] as $empty
  | (if ($empty | all(.[]; test("^.+-[0-9]+$"))) then $empty
     else die("a container key has no number") end)
  | unique | natural_sort
  | . as $keys
  | [range(0; length; PROBE_CHUNK) as $i | $keys[$i:$i + PROBE_CHUNK]]
  | to_entries[]
  | both("probe-\(.key + 1)";
         "parent in (\(.value | join(", "))) AND statusCategory = Done ORDER BY key ASC";
         LINK_FIELDS);

# --- Prepare -------------------------------------------------------------------------

# The input is an array of {kind, data}, one per JSON value in the saved files: kind
# is types, containers, children, recent_closed, or probe. The result is the input
# of check.
#
# A search that names its fields gets back no null or empty one, so a wrapped
# response gets these defaults for a key that is absent. The defaults follow the
# fields of each query, and a key that the query never asked for stays absent. A
# bare array is the caller's own projection and gets none, so a forgotten key still
# stops check.
def CONTAINER_FILL: {parent: null, labels: [], priority: null, assignee: null, description: null};
def CHILD_FILL: {parent: null, labels: []};
def LINK_FILL: {parent: null};

# An array, a nodes object, or a whole search response.
def as_list($name):
  if type == "array" then .
  elif isobj and (.nodes | type) == "array" then .nodes
  elif isobj and (.issues | isobj) and (.issues.nodes | type) == "array" then .issues.nodes
  else die("\($name) must be an array, a nodes object, or a search response") end;

# Add the defaults to one issue's fields. An entry that is not an issue stays as it
# is, and check judges it.
def fill($d):
  if isobj and (.fields | isobj) then .fields |= ($d + .) else . end;

# The issues of one saved page.
def page_issues($name; $d):
  . as $raw
  | as_list($name)
  | if ($raw | type) == "array" then . else map(fill($d)) end;

# Keep the first entry for each key. A page can repeat an issue that changed while
# the pages loaded, and the server count still shows a missed one.
def first_of_each:
  reduce .[] as $e ({seen: {}, out: []};
    if ($e | isobj) and (($e.key | type) == "string") then
      if .seen[$e.key] then . else .seen[$e.key] = true | .out += [$e] end
    else .out += [$e] end)
  | .out;

# All the pages of one kind, joined.
def joined($all; $kind; $name; $d):
  [$all[] | select(.kind == $kind) | .data | page_issues($name; $d)] | add // [] | first_of_each;

def prepare_main:
  . as $all
  | ([$all[] | select(.kind == "types") | .data]) as $types
  | (if ($types | length) != 1 then die("the types file must hold one JSON value") else . end)
  | { types: $types[0],
      containers: joined($all; "containers"; "a containers file"; CONTAINER_FILL),
      children: joined($all; "children"; "a children file"; CHILD_FILL),
      recent_closed: joined($all; "recent_closed"; "a recent-closed file"; LINK_FILL),
      probe: joined($all; "probe"; "a probe file"; LINK_FILL) };

# --- Check: dates and statuses -------------------------------------------------------
# The next definitions repeat the date arithmetic and the status category of
# jw-align.jq. They use integer arithmetic only, because the C library date functions
# differ between machines.

# A number from digits that may carry leading zeros. Some jq versions read "08" as a
# bad number, so strip the zeros first.
def num: sub("^0+(?=[0-9])"; "") | tonumber;

def leap($y): ($y % 4 == 0 and $y % 100 != 0) or $y % 400 == 0;
def dim($y; $m):
  if $m == 2 then (if leap($y) then 29 else 28 end)
  elif ($m | IN(4, 6, 9, 11)) then 30
  else 31 end;

# A valid YYYY-MM-DD date: the pattern, and a day that the month has.
def vdate:
  type == "string"
  and test("^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$")
  and ((.[8:10] | num) <= dim((.[0:4] | num); (.[5:7] | num)));

# The day number of a valid YYYY-MM-DD date.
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

# --- Check: keys and levels ---------------------------------------------------------------

def keyok: type == "string" and test("^.+-[0-9]+$");
def project_of: sub("-[0-9]+$"; "");
def natural_key: [(.key | project_of), (.key | sub("^.*-"; "") | tonumber)];

# The level of an issue type. The first step that works wins: the level on the issue
# type, the level that $tmap gives for its name, then EPIC_LEVEL for a type named
# Epic. When none works, the run stops. A dropped level must never turn a container
# into a level-0 issue in silence.
def level_of($key; $it; $tmap):
  (if ($it | isobj) then $it else {} end) as $o
  | ($o.hierarchyLevel | lvl) as $own
  | ($o.name // null) as $name
  | if $own != null then $own
    elif ($name | type) == "string" and ($tmap | has($name)) then $tmap[$name]
    elif $name == "Epic" then EPIC_LEVEL
    else die("\($key): no hierarchy level for type \($name | tojson)") end;

# --- Check: the input -----------------------------------------------------------------------

# The keys that each kind of entry must carry. A value may be null.
def REQ: {
  containers: ["status", "issuetype", "parent", "labels", "priority", "assignee", "description", "created", "updated", "summary"],
  children: ["status", "issuetype", "parent", "labels", "created", "updated", "summary"],
  recent_closed: ["parent", "updated"],
  probe: ["parent", "updated"]
};

# The JSON types that a key may hold when it is present. The caller re-types the
# projection, and a flattened value would otherwise change a finding with exit 0.
def TYPE_RULES: [
  {f: "summary", ok: ["string"], say: "a string"},
  {f: "labels", ok: ["null", "array"], say: "null or an array"},
  {f: "status", ok: ["object"], say: "an object"},
  {f: "issuetype", ok: ["object"], say: "an object"},
  {f: "priority", ok: ["null", "object", "string"], say: "null, an object, or a string"},
  {f: "assignee", ok: ["null", "object", "string"], say: "null, an object, or a string"},
  {f: "description", ok: ["null", "string", "object"], say: "null, a string, or an object"},
  {f: "created", ok: ["string"], say: "a string"},
  {f: "updated", ok: ["string"], say: "a string"}
];

# One issue entry, checked for its required keys, their types, its dates, and its
# status category. An open or closed state that cannot be read must stop the run.
def check_entry($kind):
  (if isobj then . else die("an entry in \($kind) is not an object") end)
  | (if (.key | keyok) then . else die("issue key \(.key | tojson) has no project prefix") end)
  | (if (.fields | isobj) then . else die("\(.key): no fields object") end)
  | .key as $k
  | reduce REQ[$kind][] as $r (.;
      if (.fields | has($r)) then .
      else die("\($k): missing required key \($r)") end)
  | reduce TYPE_RULES[] as $t (.;
      if (.fields | has($t.f)) then
        (.fields[$t.f] | type) as $ty
        | if ($t.ok | any(. == $ty)) then .
          else die("\($k): \($t.f) must be \($t.say)") end
      else . end)
  | reduce ["created", "updated"][] as $f (.;
      if (.fields | has($f)) and ((.fields[$f][0:10] | vdate) | not)
      then die("\($k): \($f) must start with a date, YYYY-MM-DD")
      else . end)
  | (if (.fields | has("status")) and ((.fields.status | cat) == null)
     then die("\($k): status has no category") else . end)
  | (.fields.parent) as $p
  | if $p == null then .
    elif ($p | isobj | not) or (($p.key | keyok) | not) then
      die("\($k): parent must be null or an object with a key")
    elif ($kind | IN("containers", "children")) | not then .
    else
      ($p | if (.fields | isobj) then .fields else . end) as $n
      | (if ($n | has("status")) then .
         else die("\($k): parent \($p.key) lacks required key status") end)
      | (if ($n.status | cat) == null then die("\($k): parent \($p.key) has a status with no category") else . end)
    end;

# --- Check: the report --------------------------------------------------------------------------

def CODES: ["ready-to-close", "empty-container", "open-under-closed", "missing-section",
            "no-parent", "stale", "long-running", "too-large", "catch-all-large"];
def ACT: ["ready-to-close", "empty-container", "open-under-closed", "missing-section"];

# The key of an issue's parent, or null.
def pkey: (.fields.parent // null) | if isobj then .key else null end;

# One finding. The level is act for the first four codes and notice for the rest.
def finding($code; $r; $detail):
  { code: $code,
    level: (if ACT | any(. == $code) then "act" else "notice" end),
    key: $r.key, type: $r.type, status: $r.status, summary: $r.summary }
  + (if $detail == null then {} else {detail: $detail} end);

# The nested parent of an entry: its key, status, and whether it is a container. A
# container is a parent whose type has level 1 or more. A parent without a nested
# type counts as a container when it is among the fetched containers. A parent that
# is among the fetched containers keeps the status of that record, because the nested
# status is only a copy that the child carries.
def parent_info($tmap; $cset):
  (.fields.parent // null) as $p
  | if $p == null then null
    else
      ($p | if (.fields | isobj) then .fields else . end) as $n
      | { key: $p.key,
          cat: (if $cset[$p.key] != null then $cset[$p.key].cat else ($n.status | cat) end),
          status: (if $cset[$p.key] != null then $cset[$p.key].status else ($n.status.name // null) end),
          container: (if ($n.issuetype | isobj)
                      then (level_of($p.key; $n.issuetype; $tmap) >= EPIC_LEVEL)
                      else ($cset[$p.key] != null) end) }
    end;

# A record of one container or child, with the facts that the rules read.
def record($tmap; $cset; $mark):
  { key: .key,
    type: (.fields.issuetype.name // null),
    level: level_of(.key; .fields.issuetype; $tmap),
    summary: .fields.summary,
    cat: (.fields.status | cat),
    status: (.fields.status.name // null),
    labels: (.fields.labels // []),
    created: (.fields.created[0:10]),
    updated: (.fields.updated[0:10]),
    updated_full: .fields.updated,
    description: .fields.description,
    parent: parent_info($tmap; $cset),
    catch_all: ((.fields.labels // []) | any(. == $mark)) };

# The type names with their levels, from the types entry.
def type_list:
  if type == "array" then .
  elif isobj and (.issueTypes | type) == "array" then .issueTypes
  else die("types must be an array or an issueTypes object") end;

# --- Check: the rules -------------------------------------------------------------------------------
# One function for each rule. Each takes the context and prints findings.

# An open container with at least one child, and no open child.
def rule_ready_to_close($x):
  $x.open_containers[]
  | select((.catch_all | not) and ($x.open_n[.key] // 0) == 0 and ($x.closed_n[.key] // 0) >= 1)
  | finding("ready-to-close"; .; {closed_children: $x.closed_n[.key]});

# An open container with no child of any status, in progress or past the grace period.
def rule_empty_container($x):
  $x.open_containers[]
  | select((.catch_all | not) and ($x.open_n[.key] // 0) == 0 and ($x.closed_n[.key] // 0) == 0)
  | ((($x.today) - (.created | days))) as $age
  | select(.cat == "indeterminate" or $age >= $x.cfg.review.empty_grace_days)
  | finding("empty-container"; .; {age_days: $age, status: .status});

# An open issue under a parent that is a closed container.
def rule_open_under_closed($x):
  $x.open_issues[]
  | select(.parent != null and .parent.cat == "done" and .parent.container)
  | finding("open-under-closed"; .; {parent: .parent.key, parent_status: .parent.status});

# An open container that lacks a section its rule requires. A marked catch-all uses
# catch_all_sections in place of the rule of its type. The missing keys run in the
# canonical order.
def rule_missing_section($x):
  ($x.cfg.required_sections // {}) as $rs
  | $x.open_containers[]
  | . as $c
  | (if .catch_all then $x.cfg.review.catch_all_sections
     else ((if .type == null then null else $rs[.type] end) // $rs["*"] // []) end) as $req
  | (.description | sections) as $sec
  | [SECTION_KEYS[] | select(. as $k | ($req | any(. == $k)) and ($sec | has($k) | not))] as $miss
  | select(($miss | length) > 0)
  | finding("missing-section"; $c; {missing: $miss});

# A threshold from a per-type map, or 0 when the map holds no entry for the type.
# A value of 0 exempts the type from the rule.
def limit($m; $type): (if $type == null then null else $m[$type] end) // 0;

# An open container below the anchor level with no parent. A parent in another
# project is a parent.
def rule_no_parent($x):
  $x.open_containers[]
  | select(.parent == null and .level < $x.anchor)
  | finding("no-parent"; .; null);

# An Epic or Project in progress, with no update in stale_days. The newest update of
# the container, its open children, and its closed children counts.
def rule_stale($x):
  $x.open_containers[]
  | select((.catch_all | not) and .cat == "indeterminate" and limit($x.cfg.review.max_age_days; .type) > 0)
  | ([.updated, $x.newest[.key]] | map(select(. != null)) | max) as $newest
  | ($x.today - ($newest | days)) as $since
  | select($since >= $x.cfg.review.stale_days)
  | finding("stale"; .; {days_since_update: $since, newest_update: $newest, stale_days: $x.cfg.review.stale_days});

# An open container that is as old as max_age_days for its type, or older.
def rule_long_running($x):
  $x.open_containers[]
  | select((.catch_all | not) and limit($x.cfg.review.max_age_days; .type) > 0)
  | limit($x.cfg.review.max_age_days; .type) as $max
  | ($x.today - (.created | days)) as $age
  | select($age >= $max)
  | finding("long-running"; .; {age_days: $age, max_age_days: $max});

# An open container with more open children than max_children for its type.
def rule_too_large($x):
  $x.open_containers[]
  | select((.catch_all | not) and limit($x.cfg.review.max_children; .type) > 0)
  | limit($x.cfg.review.max_children; .type) as $max
  | ($x.open_n[.key] // 0) as $n
  | select($n > $max)
  | finding("too-large"; .; {open_children: $n, max_children: $max});

# A marked catch-all with more open children than max_children_catch_all. A value of
# 0 turns the rule off.
def rule_catch_all_large($x):
  $x.cfg.review.max_children_catch_all as $max
  | $x.open_containers[]
  | select(.catch_all and $max > 0)
  | ($x.open_n[.key] // 0) as $n
  | select($n > $max)
  | finding("catch-all-large"; .; {open_children: $n, max_children_catch_all: $max});

def all_findings($x):
  [ rule_ready_to_close($x),
    rule_empty_container($x),
    rule_open_under_closed($x),
    rule_missing_section($x),
    rule_no_parent($x),
    rule_stale($x),
    rule_long_running($x),
    rule_too_large($x),
    rule_catch_all_large($x) ];

# A string as plain text inside a regular expression.
def re_escape: gsub("(?<c>[\\\\.^$|?*+()\\[\\]{}])"; "\\" + .c);

# The hint words that a summary holds. A hint matches from the start of a word, in any
# case, so "debt" finds "Technical Debt" and not "indebted". The words come back in
# the order of the setting.
def hints_in($summary; $words):
  [$words[] | select(. as $h | $summary | test("(^|[^a-z0-9])" + ($h | re_escape); "i"))];

# --- Check: entry ------------------------------------------------------------------------------------

def EXPECT_NAMES: ["children", "containers", "probe", "recent_closed"];

def check_main:
  (if length == 1 and (.[0] | isobj) then .[0]
   else die("the input must be one JSON object") end) as $in
  | (["types", "containers", "children", "recent_closed", "probe"] | map(. as $k | select($in | has($k) | not))) as $absent
  | (if ($absent | length) > 0 then die("the input has no \($absent[0]) key") else . end)
  | (["containers", "children", "recent_closed", "probe"] | map(select(($in[.] | type) != "array"))) as $notlist
  | (if ($notlist | length) > 0 then die("\($notlist[0]) must be an array") else . end)
  | ($in.types | type_list
     | map(if isobj and (.name | type) == "string" and ((.hierarchyLevel | lvl) != null)
           then {key: .name, value: (.hierarchyLevel | lvl)}
           else die("every entry in types needs a name and a hierarchyLevel") end)
     | from_entries) as $tmap
  | ({containers: ($in.containers | length), children: ($in.children | length),
      recent_closed: ($in.recent_closed | length), probe: ($in.probe | length)}) as $held
  | ([EXPECT_NAMES[] as $n | select($expect | has($n)) | select($expect[$n] != $held[$n])
      | "\($n) expected \($expect[$n]), held \($held[$n])"]) as $off
  | (if ($off | length) > 0 then die("count mismatch: " + ($off | join("; "))) else . end)
  | ($tmap | [.[]] | any(. > EPIC_LEVEL)) as $applies
  | if ($applies | not) then
      {meta: {applies: false, today: $today, project: null, input: $held, expected: $expect}}
    else
      ($cfg.review.catch_all_label) as $mark
      | ($in.containers | map(check_entry("containers")) | sort_by(natural_key)) as $craw
      | ($in.children | map(check_entry("children")) | sort_by(natural_key)) as $kraw
      | ($in.recent_closed | map(check_entry("recent_closed"))) as $rraw
      | ($in.probe | map(check_entry("probe"))) as $praw
      | (([$craw[].key] + [$kraw[].key]) | group_by(.) | map(select(length > 1)) | .[0][0]) as $dup
      | (if $dup != null then die("duplicate key \($dup) in the input") else . end)
      | (reduce $craw[] as $c ({}; .[$c.key] = {cat: ($c.fields.status | cat), status: ($c.fields.status.name // null)})) as $cset
      | ($craw | map(record($tmap; $cset; $mark))) as $conts
      | ($kraw | map(record($tmap; $cset; $mark))) as $kids
      | ($today | days) as $today_n
      | ([$conts[], $kids[] | select(.cat != "done")]) as $open
      | ($cfg.anchor_type) as $at
      | (if $at == null then ($tmap | [.[]] | max)
         elif ($at | type) == "string" and ($tmap | has($at)) then $tmap[$at]
         else die("hierarchy.anchor_type \($at | tojson) names no issue type in types") end) as $anchor
      | { today: $today_n,
          cfg: $cfg,
          anchor: $anchor,
          newest: (reduce (($open[] | select(.parent != null) | {p: .parent.key, u: .updated}),
                           (($rraw[], $praw[]) | select(pkey != null) | {p: pkey, u: .fields.updated[0:10]})) as $e
                     ({}; .[$e.p] = ([.[$e.p], $e.u] | map(select(. != null)) | max))),
          open_containers: [$conts[] | select(.cat != "done")],
          open_issues: $open,
          open_n: (reduce ($open[] | select(.parent != null) | .parent.key) as $p ({}; .[$p] += 1)),
          open_child_keys: (reduce ($open[] | select(.parent != null) | {p: .parent.key, k: .key}) as $e ({}; .[$e.p] += [$e.k])
                            | map_values(sort_by([(. | project_of), (. | sub("^.*-"; "") | tonumber)]))),
          closed_n: (reduce (($rraw[], $praw[]) | select(pkey != null) | {p: pkey, k: .key}) as $e ({}; .[$e.p][$e.k] = true)
                     | map_values(length)) } as $x
      | (reduce ($conts[], $kids[]) as $r ({}; .[$r.key] = $r.labels)) as $labels
      | (all_findings($x)) as $all
      | ([$all[] | select(. as $f | ($labels[$f.key] // []) | any(. == ("review-ok-" + $f.code)) | not)]) as $found
      | ($all | length - ($found | length)) as $dismissed
      | ($found | sort_by([(if .level == "act" then 0 else 1 end), (. as $f | CODES | index($f.code)), (.key | project_of), (.key | sub("^.*-"; "") | tonumber)])) as $findings
      | ([$conts[] | select(.catch_all)]) as $cas
      | ([$findings[] | select(.code == "ready-to-close") | .key]) as $rtc
      | { meta: { applies: true, today: $today, levels: $tmap,
                  project: ([$conts[], $kids[] | .key | project_of] | group_by(.) | map({p: .[0], n: length}) | sort_by([-.n, .p]) | .[0].p),
                  input: $held, expected: $expect },
          counts: { by_code: (reduce CODES[] as $c ({}; .[$c] = ([$findings[] | select(.code == $c)] | length))),
                    by_type: (reduce $findings[] as $f ({}; .[$f.type] += 1)),
                    dismissed: $dismissed },
          findings: $findings,
          candidates: ([$conts[] | select(.catch_all or (.key | IN($rtc[])))
                        | {key, description: (.description | desc_text)}]),
          containers: [$x.open_containers[]
                       | {key, type, level, status, summary, parent: (.parent | if . == null then null else .key end),
                          updated: .updated_full, open_child_keys: ($x.open_child_keys[.key] // [])}],
          catch_alls: ($cas | map({key, type, summary, open_children: ($x.open_n[.key] // 0)})),
          orphans: [$kids[] | select(.cat != "done" and .parent == null and (.type | IN($cfg.intake_types[]) | not))
                    | {key, summary, type, labels}],
          hints: [$x.open_containers[] | select(.catch_all | not)
                  | . as $c | hints_in($c.summary; $cfg.review.catch_all_hints) as $m
                  | select(($m | length) > 0)
                  | {key, type, summary, matched: $m}] }
    end;

# --- Digest --------------------------------------------------------------------------------
# The digest is plain text, one tab-separated row for each item that needs judgment. A
# tab or a line break in a field becomes a space, so a row always has its fields. No
# field is cut. The candidate texts are the one exception to the one-row rule: each text
# line carries one tab in front, so a line of a description can never pass for a header.

def one_line: gsub("[\t\n\r]"; " ");
def row: map(if . == null then "" else tostring end | one_line) | join("\t");

# Words that name no theme. A word of fewer than 3 letters never counts either.
def STOP_WORDS: ["the", "and", "for", "with", "from", "into", "that", "this", "are", "not", "how",
                 "when", "why", "what", "use", "using", "add", "fix", "update", "make", "new",
                 "all", "can", "does", "our", "out"];
def words_of:
  ascii_downcase | [scan("[a-z0-9]+")]
  | map(select(length >= 3 and (. as $w | STOP_WORDS | index($w) | not))) | unique;

# Each orphan in exactly one group. The group is the first shared label, else the most
# frequent title word that two or more orphans share, else ungrouped. "First" and "most
# frequent" both mean: shared by the most orphans, then first in the alphabet.
def grouped:
  . as $orphans
  | (reduce ($orphans[] | .labels | unique[]) as $l ({}; .[$l] += 1)) as $lf
  | (reduce ($orphans[] | .summary | words_of[]) as $w ({}; .[$w] += 1)) as $wf
  | ($orphans | map(. as $o
      | ([$o.labels | unique[] | select($lf[.] >= 2) | {n: ., f: $lf[.]}] | sort_by([-.f, .n]) | .[0].n) as $l
      | ([$o.summary | words_of[] | select($wf[.] >= 2) | {n: ., f: $wf[.]}] | sort_by([-.f, .n]) | .[0].n) as $w
      | $o + {group: (if $l != null then "label:" + $l
                      elif $w != null then "word:" + $w
                      else "ungrouped" end)})) as $assigned
  | (reduce $assigned[] as $o ({}; .[$o.group] += 1)) as $size
  | $assigned
  | sort_by([(.group == "ungrouped"), -($size[.group]), .group] + natural_key);

def finding_row: [.code, .key, .type, .status, .summary] | row;

def digest_main:
  (if length == 1 and (.[0] | isobj) then .[0] else die("the report must be one JSON object") end) as $r
  | (if ($r.meta | isobj) then . else die("the report has no meta key") end)
  | if $r.meta.applies == false then "# applies=false today=\($r.meta.today)"
    else
      (["findings", "orphans", "candidates", "catch_alls", "hints"] | map(. as $k | select($r | has($k) | not)) | .[0]) as $absent
      | (if $absent != null then die("the report has no \($absent) key") else . end)
      | ($r.meta.expected // {}) as $ex
      | (["containers", "children", "recent_closed", "probe"] | map(select(. as $n | $ex | has($n)))) as $verified
      | ($r.meta.input) as $in
      | [ "# today=\($r.meta.today) project=\($r.meta.project // "none") containers=\($in.containers) children=\($in.children) recent_closed=\($in.recent_closed) probe=\($in.probe) verified=\(if ($verified | length) == 0 then "none" else ($verified | join(",")) end)",
          "== act",
          ($r.findings[] | select(.level == "act") | finding_row),
          "== notice",
          ($r.findings[] | select(.level == "notice" and .code != "no-parent") | finding_row),
          "== orphans",
          ($r.orphans | grouped[] | [.group, .key, .type, (.labels | join(",")), .summary] | row),
          "== no-parent",
          ($r.findings[] | select(.code == "no-parent") | finding_row),
          "== catch-all-hints",
          ($r.catch_alls[] | ["catch-all", .key, .type, .open_children, .summary] | row),
          ($r.hints[] | ["hint", .key, .type, (.matched | join(",")), .summary] | row),
          "== candidate-text",
          ($r.candidates[] | "-- \(.key)", (.description | if . == "" then empty else split("\n")[] | "\t" + . end)),
          "== containers",
          ($r.containers[] | [.key, .type, .status, (.open_child_keys | length), .parent, .summary] | row)
        ]
      | join("\n")
    end;

# --- Entry -----------------------------------------------------------------------------

if $mode == "queries" then queries_main
elif $mode == "probe" then probe_main
elif $mode == "prepare" then prepare_main
elif $mode == "check" then check_main
elif $mode == "digest" then digest_main
else die("unknown mode \($mode)") end
