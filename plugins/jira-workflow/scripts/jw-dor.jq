# Definition of Ready check, the jq half of jw-dor.sh.
#
# Input:     {key, fields} for one issue.
# Variables: $res            output of jw-resolve.sh (scale, points field, epic field)
#            $stance         the resolved agile_stance
#            $epic_required  "false" turns the epic-link criterion off
#            $fetched        "all" when the caller fetched with fields ["*all"]
#            $accept         "acceptance_criteria" when the caller read the
#                            description and accepts it as criteria on review
#            $omitted        "yes" when the connector omits a requested field that has no
#                            value, so a cached field that the issue lacks is unset
#
# Uses only jq 1.6 builtins: no trim, abs, or pick.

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

# A section label: the whole line is the label, in a heading, in bold, or
# plain, with or without a trailing colon. AC counts only with its colon.
def label_line:
  ascii_downcase | strip
  | sub("^h[1-6]\\.\\s*"; "") | sub("^#+\\s*"; "")
  | strip | unwrap | strip
  | . as $a
  | ($a | test(":\\s*$")) as $colon
  | ($a | sub(":\\s*$"; "") | strip | unwrap | strip) as $core
  | ($core | test("^(acceptance( criteri(a|on))?|definition of done|dod)$"))
    or ($colon and $core == "ac");

def stripm: sub("^\\s*([-*+•]|[0-9]+[.)])\\s+"; "") | sub("^[*_]+"; "") | strip;

# Given/When/Then is the criteria themselves, so it needs no label. A line
# that opens with Given counts only with a Then on it or on a later line.
def has_gwt($lines):
  ($lines | map(ascii_downcase | stripm)) as $ls
  | any(range(0; $ls | length);
        . as $i
        | $ls[$i] as $l
        | ($l | test("^given\\b"))
          and (($l | test("\\bthen\\b"))
               or any($ls[$i + 1:][]; test("^(and\\s+)?then\\b"))));

def has_value: . != null and . != "" and . != 0 and . != "0" and . != [] and . != {};

def pass($c): {criterion: $c, status: "pass"};
def gap($c; $sev; $msg; $hint): {criterion: $c, status: $sev, message: $msg, fix_hint: $hint};
def skip($c; $why): {criterion: $c, status: "skip", reason: $why};
def need($c): {criterion: $c, status: "need"};

. as $issue
| ($issue.fields) as $f
| ($f.description) as $d
| (if $d == null then ""
   elif ($d | type) == "string" then $d
   elif ($d | type) == "object" or ($d | type) == "array" then ($d | adf_text)
   else ($d | tostring) end) as $dtext
| ($dtext | strip) as $dtrim
| ($dtext | split("\n")) as $lines
| ($f.issuetype // {}) as $it
| (($it.hierarchyLevel // null) | if . == null then null else (try tonumber catch null) end) as $lvl
| (if $lvl != null then $lvl > 0
   else (($it.name // "") | ascii_downcase) == "epic" end) as $epic_tier

| (if ($dtrim | length) == 0 then
     gap("description"; "FAIL"; "Description is empty";
         "Draft a description from the summary and the conversation")
   elif ($dtrim | length) < 50 then
     gap("description"; "WARN"; "Description is under 50 characters, likely a placeholder";
         "Expand the description: context, scope, and why")
   else pass("description") end) as $r_desc

| (if (($lines | any(.[]; label_line)) or has_gwt($lines)) then pass("acceptance_criteria")
   elif $accept == "acceptance_criteria" and ($dtrim | length) > 0 then
     pass("acceptance_criteria") + {accepted: true}
   else
     # The label match is strict, so a real description gets a second opinion.
     # An empty one has nothing to read.
     gap("acceptance_criteria"; "FAIL"; "No acceptance criteria section found in description";
         "Draft AC based on the summary and description context")
     + (if ($dtrim | length) > 0 then {second_opinion: true} else {} end)
   end) as $r_ac

# Story points. A cache hit names the field. A miss scans the known candidates.
| (($res.points_scale // "tshirt") as $scale
   | $res.points_field as $pf
   | if $epic_tier then skip("story_points"; "Not evaluated: issue is epic-tier")
     elif $scale == "none" then skip("story_points"; "Not evaluated: points_scale is none")
     elif $pf != null then
       $pf.field_id as $fid
       | ($pf.type // null) as $ptype
       | if $fid == null then
           skip("story_points"; "Not evaluated: no points field is recorded for this issue type")
         elif ($scale == "tshirt" and $ptype == "number") then
           skip("story_points"; "Not evaluated: points_scale is tshirt but the resolved field is numeric; no mapping is configured")
         elif ($scale != "tshirt" and $ptype == "option") then
           skip("story_points"; "Not evaluated: points_scale is \($scale) but the resolved field is an option list; no mapping is configured")
         elif ($f | has($fid) | not) then
           (if $omitted == "yes"
            then gap("story_points"; "FAIL"; "Story points are not set"; "Pick an estimate on the \($scale) scale")
            else skip("story_points"; "Not evaluated: field absent from the issue object — the caller did not request it") end)
         elif ($f[$fid] | has_value) then pass("story_points")
         else gap("story_points"; "FAIL"; "Story points are not set"; "Pick an estimate on the \($scale) scale") end
     else
       (["customfield_10016", "customfield_10028", "story_points", "points"]
        | map(select(. as $k | $f | has($k)))) as $present
       | if ($present | length) == 0 then
           (if $fetched == "all"
            then skip("story_points"; "Not evaluated: no known points field on this issue — run jira-setup")
            else need("story_points") end)
         else
           ([$present[] | select(. as $k | $f[$k] | has_value)] | first) as $hit
           | if $hit != null then
               # The scale and the field type must agree on a scan too. Otherwise
               # the verdict flips once the cache records the field.
               (if ($f[$hit] | type) == "number" then "number" else "option" end) as $ptype
               | (if $ptype == "number" then {discovered: {field_id: $hit, type: "number"}} else {} end) as $disc
               | if ($scale == "tshirt" and $ptype == "number") then
                   skip("story_points"; "Not evaluated: points_scale is tshirt but the resolved field is numeric; no mapping is configured") + $disc
                 elif ($scale != "tshirt" and $ptype == "option") then
                   skip("story_points"; "Not evaluated: points_scale is \($scale) but the resolved field is an option list; no mapping is configured")
                 elif $ptype == "option" then
                   # The cache needs the option list to write a size back, and a
                   # scan cannot supply it. Record nothing and say so.
                   pass("story_points")
                   + {note: "Points were read from the option field \($hit). The cache has no option list for it: run jira-setup to record the field."}
                 else pass("story_points") + $disc end
             else gap("story_points"; "FAIL";
                      "Story points are not set (checked: \($present | join(", ")))";
                      "Pick an estimate on the \($scale) scale") end
         end
     end) as $r_points

# Epic link. Same shape: a hit names the field, a miss scans the candidates.
| ($res.epic_link_field as $ef
   | if $epic_tier then skip("epic_link"; "Not evaluated: issue is epic-tier")
     elif $epic_required == "false" then skip("epic_link"; "Not evaluated: require_epic_link is false")
     elif $ef != null then
       $ef.field_id as $fid
       | if $fid == null then
           skip("epic_link"; "Not evaluated: no field on this issue type carries an epic link")
         elif ($f | has($fid) | not) then
           (if $omitted == "yes"
            then gap("epic_link"; "FAIL"; "No epic link is set"; "Link the issue to an epic")
            else skip("epic_link"; "Not evaluated: field absent from the issue object — the caller did not request it") end)
         elif ($f[$fid] | has_value) then pass("epic_link")
         else gap("epic_link"; "FAIL"; "No epic link is set"; "Link the issue to an epic") end
     else
       (["customfield_10014", "customfield_10008", "parent", "epic"]
        | map(select(. as $k | $f | has($k)))) as $present
       | if ($present | length) == 0 then
           (if $fetched == "all"
            then gap("epic_link"; "FAIL";
                     "No epic link found: none of customfield_10014, customfield_10008, parent, or epic is on the issue";
                     "Link the issue to an epic")
            else need("epic_link") end)
         else
           ([$present[] | select(. as $k | $f[$k] | has_value)] | first) as $hit
           | if $hit != null then pass("epic_link") + {discovered: {field_id: $hit}}
             else gap("epic_link"; "FAIL";
                      "No epic link is set (checked: \($present | join(", ")))";
                      "Link the issue to an epic") end
         end
     end) as $r_epic

| (if ($f.assignee // null) == null
   then gap("assignee"; "FAIL"; "Issue has no assignee"; "Assign the issue")
   else pass("assignee") end) as $r_assignee

| [$r_desc, $r_ac, $r_points, $r_epic, $r_assignee] as $rs
| ([$rs[] | select(.status == "need") | .criterion]) as $pending
| ($f.status // {}) as $st
| ((if (($st.name // "") | ascii_downcase) == "done" or ($st.statusCategory.key // "") == "done"
    then ["Issue is already Done; evaluated anyway"] else [] end)
   + (if any($rs[]; .accepted == true)
      then ["Acceptance criteria accepted on review: no label or Given/When/Then matched"] else [] end)
   + [$rs[] | .note // empty]) as $notes

| if ($pending | length) > 0 then
    # The caller fetched a named field list and the cache cannot say which
    # field to read. Any verdict now would read a missing field as an empty one.
    {issue_key: $issue.key, summary: ($f.summary // ""), issue_type: ($it.name // ""),
     agile_stance: $stance, resolved: $res, overall: null, needs_full_fetch: true, pending_criteria: $pending,
     reason: "Cache miss for \($pending | join(", ")) and no candidate field on the issue: fetch with fields [\"*all\"] and run again with --fetched all",
     gaps: [], skipped_criteria: [], ready_count: null, total_criteria: null, notes: $notes}
  else
    ($rs | map(select(.status == "FAIL" or .status == "WARN"))) as $gaps
    | ($rs | map(select(.status == "skip"))) as $skips
    | ($rs | map(select(.status | IN("pass", "FAIL", "WARN")))) as $evaluated
    | {issue_key: $issue.key, summary: ($f.summary // ""), issue_type: ($it.name // ""),
       agile_stance: $stance, resolved: $res,
       overall: (if any($gaps[]; .status == "FAIL") then "FAIL"
                 elif ($gaps | length) > 0 then "WARN" else "PASS" end),
       needs_full_fetch: false,
       gaps: ($gaps | map({criterion, severity: .status, message, fixable: true, fix_hint}
                          + (if .second_opinion == true then {second_opinion: true} else {} end))),
       ready_count: ($evaluated | map(select(.status == "pass")) | length),
       total_criteria: ($evaluated | length),
       skipped_criteria: ($skips | map({criterion, reason})),
       discovered: ([$rs[] | select(.discovered != null)
                     | {key: (if .criterion == "story_points" then "points" else "epic_link" end),
                        value: .discovered}] | from_entries),
       notes: $notes}
  end
