# Checks pages of furca-docc: every tag is closed in order, there are no
# scripts, handlers or resources but the style sheet, ids are unique, and
# every relative link leads to a page and an anchor among the files given.
#
#   awk -f check_html.awk FILE...
#
# Text is escaped, so every `<` starts a tag. Prints what is wrong and
# exits with status 1.
function wrong(message) { print FILENAME ":" FNR ": " message; bad = 1 }
function finish_file() { if (depth > 0) { print last ": <" open[depth] "> is not closed"; bad = 1 } depth = 0 }
FNR == 1 { finish_file(); last = FILENAME; pages[FILENAME] = 1 }
{
    rest = $0
    while (match(rest, /<[^>]*>/)) {
        tag = substr(rest, RSTART + 1, RLENGTH - 2)
        rest = substr(rest, RSTART + RLENGTH)
        name = tag
        sub(/[ \t].*/, "", name)
        if (name == "!DOCTYPE" || name == "meta") continue
        if (name == "link") {
            if (tag !~ /href="(\.\.\/)?style\.css"$/) wrong("loads " tag)
            continue
        }
        if (name ~ /^\//) {
            if (depth == 0 || open[depth] != substr(name, 2)) wrong("unexpected <" name ">")
            else depth--
            continue
        }
        if (name !~ /^(html|head|title|body|nav|main|section|article|h[1-6]|p|a|ul|ol|li|dl|dt|dd|code|pre|em|strong)$/)
            wrong("element <" name ">")
        # The attributes, without the quoted values.
        attributes = tag
        gsub(/"[^"]*"/, "", attributes)
        sub(/^[^ ]*/, "", attributes)
        if (attributes !~ /^( (href|id|class|start)=)*$/) wrong("attributes of <" tag ">")
        open[++depth] = name
        if (match(tag, / id="[^"]*"/)) {
            id = FILENAME "#" substr(tag, RSTART + 5, RLENGTH - 6)
            if (id in ids) wrong("the id " id " is there twice")
            ids[id] = 1
        }
        if (match(tag, / href="[^"]*"/)) {
            target = substr(tag, RSTART + 7, RLENGTH - 8)
            if (target !~ /^[A-Za-z]+:/) { links[++count] = target; from[count] = FILENAME; at[count] = FNR }
        }
    }
    if (rest ~ /</) wrong("a tag over several lines")
}
END {
    finish_file()
    for (i = 1; i <= count; i++) {
        target = links[i]
        fragment = ""
        if (match(target, /#/)) { fragment = substr(target, RSTART); target = substr(target, 1, RSTART - 1) }
        page = from[i]
        if (target != "") {
            directory = page
            sub(/[^\/]*$/, "", directory)
            while (target ~ /^\.\.\//) { target = substr(target, 4); sub(/[^\/]*\/$/, "", directory) }
            page = directory target
        }
        if (!(page in pages)) { print from[i] ":" at[i] ": no page " page; bad = 1 }
        else if (fragment != "" && !((page fragment) in ids)) { print from[i] ":" at[i] ": no anchor " page fragment; bad = 1 }
    }
    exit bad
}
