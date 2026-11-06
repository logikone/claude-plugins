# jw-review.jq — the hierarchy review. Run it through jw-review.sh.
#
# The report is a pure function of the input, $cfg (the resolved hierarchy
# settings), and the date. Nothing here reads a clock, a file, or the network.
#
# jq 1.6 built-ins only. Always write else. The development machine runs a newer
# jq, so the tests also run under a real 1.6.
#
# Variables from the command line: $cfg, $project, $mode. The input is a list of
# {kind, data} values, one for each file that jw-review.sh read.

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

# --- Entry -----------------------------------------------------------------------------

if $mode == "queries" then queries_main
elif $mode == "probe" then probe_main
else die("unknown mode \($mode)") end
