# Run this filter through jw-rank.sh with jq 1.6 or later.
def fail($message): error("jw-rank: " + $message);
def key_ok: type == "string" and test("^[A-Za-z][A-Za-z0-9_]*-[0-9]+$");
def date_seconds: . + "T00:00:00Z" | fromdateiso8601;
def valid_date:
  . as $date | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
  and (try (date_seconds | strftime("%Y-%m-%d") == $date) catch false);

# A wrapped page can carry the server count. Refuse a partial page.
def rows:
  if type == "array" then .
  elif type == "object" then
    (.issues // .) as $page
    | (if ($page | type) == "array" then $page else $page.nodes end) as $rows
    | if ($rows | type) != "array" then fail("expected an issue array")
      elif any((.total, .totalCount, $page.total?, $page.totalCount?); . != null and . != ($rows | length))
           or any((., $page) | objects; .pageInfo.hasNextPage == true)
      then fail("incomplete issue page")
      else $rows end
  else fail("expected an issue array") end;

def level:
  tonumber | if . == floor then floor else fail("invalid hierarchy level") end;

def category:
  (.statusCategory.key // .statusCategory.name // .name // "" | ascii_downcase)
  | if . == "in progress" then "indeterminate" else . end;

def priority_name:
  (if type == "object" then .name else . end)
  | if . == null or type == "string" then . else fail("invalid priority") end;

def type_levels:
  (if type == "array" then . else .issueTypes end)
  | if type != "array" or length == 0 then fail("expected issue types") else . end
  | reduce .[] as $t ({};
      if ($t.name | type != "string" or length == 0) then fail("expected an issue type name")
      else .[$t.name] = ($t.hierarchyLevel | level) end);

def normalized($types):
  if (.key | key_ok | not) or (.fields | type) != "object" then fail("expected an issue with a key and fields")
  else . end
  | .fields as $f
  | if ($f.status | type) != "object" or ($f.issuetype | type) != "object"
       or ($f.parent != null and ($f.parent.key | key_ok | not))
       or ($f.issuelinks != null and ($f.issuelinks | type) != "array")
       or ($f.duedate != null and ($f.duedate | valid_date | not))
    then fail("invalid fields on " + .key) else . end
  | {key, summary: $f.summary, parent: $f.parent.key, priority: ($f.priority | priority_name),
     category: ($f.status | category), due: $f.duedate, links: ($f.issuelinks // []),
     assignee: $f.assignee.displayName,
     level: (($f.issuetype.hierarchyLevel // $types[$f.issuetype.name]) | level)};

# The root can appear only as a parent key. Connect it to the nearest supplied ancestor.
def root_node($root; $issues; $ancestors):
  ([$issues[].fields.parent | select(.key == $root) | .fields.priority | priority_name]
    | map(select(. != null)) | unique) as $names
  | if ($names | length) > 1 then fail("conflicting priorities for " + $root) else . end
  | {key: $root, priority: $names[0], parent: ($ancestors | min_by(.level) | .key)};

# Follow parent keys for ownership. Issue links never assign a leaf to an Epic.
def lineage($nodes):
  def walk_up($key; $path):
    if $key == null then $path
    elif $path | index($key) != null then fail("parent cycle at " + $key)
    else walk_up($nodes[$key].parent; $path + [$key]) end;
  walk_up(.key; []);

def priority_rank: . as $name | ($cfg.priority_order | index($name) // length);
def priority($path; $nodes):
  first($path[] as $k | $nodes[$k].priority as $p
        | select($p != null and $p != "" and ($cfg.priority_unset | index($p) == null))
        | {effective_priority: $p, priority_source: (if $k == $path[0] then "own" else "inherited:" + $k end)})
  // {effective_priority: "Medium", priority_source: "default"};

# Record both Jira views of the same dependency as one directed edge.
def edges:
  .key as $key | .links[]
  | select((.type.inward // "" | ascii_downcase) == "is blocked by")
  | if .inwardIssue != null then {blocker: .inwardIssue.key, leaf: $key}
    elif .outwardIssue != null then {blocker: $key, leaf: .outwardIssue.key}
    else fail("missing link endpoint on " + $key) end
  | if (.blocker | key_ok) and (.leaf | key_ok) then . else fail("invalid dependency key on " + $key) end;

def adjacency(source; target):
  group_by(source) | map({key: (.[0] | source), value: map(target)}) | from_entries;

# Visit each node once. Record its key after visiting all its neighbors.
def finish_order($keys; $neighbors):
  def visit($key):
    if .seen[$key] then .
    else .seen[$key] = true
      | reduce $neighbors[$key][]? as $neighbor (.; visit($neighbor))
      | .order += [$key]
    end;
  reduce $keys[] as $key ({seen: {}, order: []}; visit($key)) | .order;

# In reverse finish order, each walk on the reverse graph finds one component.
def cycle_keys($keys; $forward; $incoming):
  def collect($key):
    if .seen[$key] then .
    else .seen[$key] = true | .members += [$key]
      | reduce $incoming[$key][]? as $neighbor (.; collect($neighbor))
    end;
  reduce (finish_order($keys; $forward) | reverse[]) as $key
    ({seen: {}, cycles: {}}; if .seen[$key] then .
     else .members = [] | collect($key)
       | if (.members | length) > 1 or any($forward[$key][]?; . == $key)
         then reduce .members[] as $k (.; .cycles[$k] = true) else . end
     end) | .cycles;

def flags($due):
  if $due == null then []
  elif $due < $today then ["overdue"]
  elif (($due | date_seconds) - ($today | date_seconds)) <= 86400 * $cfg.hard_signals.due_soon_days
  then ["due soon"] else [] end;

def epic_row($owned; $leaves):
  .key as $epic
  | ([$owned[].dependents[] as $target | $leaves[$target]
      | select((.containers | index($epic)) == null and .epic != $epic)] | unique_by(.key)) as $others
  | .effective_priority = ($owned[0].effective_priority // .effective_priority)
  | .ready = ([$owned[] | select(.ready)] | length)
  | .blocked = ([$owned[] | select(.category != "indeterminate" and (.ready | not))] | length)
  | .unblocks_count = ($others | length)
  | .unblocks = ([$others[].epic] | unique);

def public_leaf: {key, summary, epic, effective_priority, priority_source, flags, dor};

# Charge a leaf to each top Epic that contains it. Nested Epics can share a leaf.
def start_keys($leaves; $top; $limit):
  reduce ($leaves[] | select(.ready)) as $leaf ({counts: {}, start: {}};
    (if $leaf.containers == [] then [$leaf.epic] else $leaf.containers end
     | map(select(. as $key | $top | index($key) != null))) as $owners
    | .counts as $counts
    | if ($owners | length) > 0 and all($owners[]; ($counts[.] // 0) < $limit)
      then .start[$leaf.key] = true | reduce $owners[] as $key (.; .counts[$key] += 1)
      else . end)
  | .start;

def groups($leaves; $start; $cycles):
  reduce $leaves[] as $leaf ({start_now: [], next_wave: [], not_ready: [], in_flight: []};
    ($leaf | public_leaf) as $row
    | if $leaf.category == "indeterminate" then .in_flight += [$row + {assignee: $leaf.assignee}]
      elif $cycles[$leaf.key] then .not_ready += [$row + {reason: "cycle"}]
      elif $leaf.dor | startswith("fail:") then .not_ready += [$row + {reason: $leaf.dor}]
      elif $start[$leaf.key] then .start_now += [$row]
      elif $leaf.ready then .next_wave += [$row + {reason: "cap", after: []}]
      elif all($leaf.after[]; $start[.]) then .next_wave += [$row + {after: $leaf.after}]
      else .not_ready += [$row + {reason: ("blocked by " + ($leaf.after | join(", ")))}] end);

if length != 1 or (.[0] | type) != "object" then fail("expected one input object") else .[0] end
| if ($today | valid_date | not) then fail("invalid --today date") else . end
| if ($dor_pages | length) != 1 or ($dor_pages[0] | type) != "object"
     or any($dor_pages[0] | to_entries[]; (.key | key_ok | not) or
            (.value | type != "string" or (test("^(pass|fail:.+)$") | not)))
  then fail("--dor requires one map of issue keys to pass or fail:<criterion>") else . end
| .root as $root
| if ($root | key_ok | not) then fail("invalid root key") else . end
| (.types | type_levels) as $types
| (.issues | rows) as $raw_issues
| ($raw_issues | to_entries | map(.key as $pos | .value | normalized($types) + {pos: $pos})) as $issues
| (.ancestors | rows | map(normalized($types))) as $ancestors
| ($issues + $ancestors) as $all
| (INDEX($all[]; .key)) as $nodes
| if ($all | length) != ($nodes | length) then fail("duplicate issue key") else . end
| (if $nodes[$root] == null then $nodes + {($root): root_node($root; $raw_issues; $ancestors)}
   else $nodes end) as $nodes
| [$issues[] | select(.key != $root)
   | lineage($nodes) as $path | ($path | index($root)) as $depth
   | if $depth == null then fail(.key + " has no path to " + $root) else . end
   | . + priority($path; $nodes) + {containers: $path[1:$depth]}] as $rows
| [$rows[] | select(.level == 0 and .category != "done")] as $open
| INDEX($open[]; .key) as $open_by_key
| ([$all[] | edges | select($open_by_key[.leaf] != null and $nodes[.blocker].category != "done")]
   | unique) as $edges
| ($edges | adjacency(.leaf; .blocker)) as $blockers
| ($edges | map(select($open_by_key[.blocker] != null))) as $internal
| ($internal | adjacency(.blocker; .leaf)) as $dependents
| ($internal | adjacency(.leaf; .blocker)) as $predecessors
| cycle_keys([$open[].key]; $dependents; $predecessors) as $cycles
| [$open[] | ($blockers[.key] // []) as $after
   | ($dor_pages[0][.key] // "unchecked") as $dor
   | . + {epic: (.containers[0] // $root), flags: flags(.due), after: $after, dor: $dor,
          dependents: ($dependents[.key] // []),
          ready: (.category != "indeterminate" and $after == [] and ($dor | startswith("fail:") | not))}]
| sort_by([(.effective_priority | priority_rank), (.dependents == []), .due == null, .due, .pos, .key]) as $leaves
| INDEX($leaves[]; .key) as $leaf_index
| [$rows[] | select(.level > 0 and .category != "done") | .key as $key
   | epic_row([$leaves[] | select(.containers | index($key) != null)]; $leaf_index)] as $epics
# Direct children of the root share one slot, including when the root is an Epic.
| ([$leaves[] | select(.epic == $root)]) as $direct
| ($epics + [select(($direct | length) > 0) | {key: $root, pos: -1} | epic_row($direct; $leaf_index)]
   | sort_by([(.effective_priority | priority_rank), -.ready, -.unblocks_count, .due == null, .due, .pos, .key])) as $ranked
| {epics: 3, leaves_per_epic: 5} as $caps
| ([$ranked[:$caps.epics][].key]) as $top
| start_keys($leaves; $top; $caps.leaves_per_epic) as $start
| {
    meta: {
      root: $root, today: $today, caps: $caps,
      settings: {priority_order: $cfg.priority_order, priority_unset: $cfg.priority_unset,
                 due_soon_days: $cfg.hard_signals.due_soon_days},
      counts: {epics: ($epics | length), open_leaves: ($open | length)}
    },
    epics: ($ranked | map(select(.key != $root)) | to_entries
            | map(.key as $i | .value
                  | {key, summary, effective_priority, ready, blocked, unblocks, unblocks_count, rank: ($i + 1)})),
    groups: groups($leaves; $start; $cycles)
  }
