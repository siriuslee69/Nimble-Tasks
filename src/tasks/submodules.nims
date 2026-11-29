## ---------------------------------------------------------------------------
## submodules <- keep every submodule on the newest commit of its main branch
## ---------------------------------------------------------------------------
##
##   updateSubmodules  for each submodule:
##
##       refuse if it has uncommitted work
##         -> fetch origin
##         -> pick the branch: .gitmodules `branch = …`, else main,
##            else master, else whatever origin calls its default
##         -> check out that branch's newest commit
##         -> bring its own nested submodules to their pins
##         -> stage the new pin
##       then ONE commit "Pin submodules to newest main" (no push)
##
##     A repo keeps a submodule where it is with:
##
##       const
##         frozenSubmodules: array[1, string] = ["submodules/zstd"]
##
##     A repo whose submodules carry big nested trees it does not need (a
##     flake that only reads the top level) keeps those out with:
##
##       const
##         skipNestedSubmodules: bool = true
##
##   submoduleStatus   which commit each submodule is pinned to
##   syncFlakePins     the flake.nix `?rev=` lines follow the submodule pins:
##
##       flake.nix  url = "git+https://github.com/me/Niri-Nim?rev=6da5516…"
##                                                ▲ name        ▲ replaced by
##       submodules/Niri-Nim  pinned at 9f01c2e…  ┘─────────────┘ this commit
##
##     An input with no submodule of the same name is left alone.
##   find             point submodules at sibling clones in the parent folder

proc submodulePaths(): seq[string] =
  ## Every `path = …` line of .gitmodules, in file order.
  var
    T: seq[string] = @[]
    raw: string = ""
  if not fileExists(".gitmodules"):
    return T
  raw = captureGit("config -f .gitmodules --get-regexp path").strip()
  for line in raw.splitLines:
    T.add(line.split(' ', maxsplit = 1)[^1].strip())
  result = T

proc submoduleName(p: string): string =
  ## p: submodule path; returns its [submodule "name"] from .gitmodules.
  var
    raw: string = captureGit("config -f .gitmodules --get-regexp path").strip()
    t: string = ""
  for line in raw.splitLines:
    if t.len == 0 and line.endsWith(" " & p):
      t = line.split(' ', maxsplit = 1)[0]
  if t.len == 0:
    stop(p & " is not listed in .gitmodules.")
  result = t[len("submodule.") .. t.len - len(".path") - 1]

proc isGitlink(p: string): bool =
  ## p: path listed in .gitmodules; true only when git really tracks it as
  ## a submodule (mode 160000). A stale entry may point at a symlink or at
  ## nothing at all.
  result = captureGit("ls-files -s -- " & quoteShell(p)).startsWith("160000")

proc isFrozen(p: string): bool =
  result = false
  when declared(frozenSubmodules):
    result = p in frozenSubmodules

proc wantsNested(): bool =
  ## false when the repo set `skipNestedSubmodules = true`.
  result = true
  when declared(skipNestedSubmodules):
    result = not skipNestedSubmodules

proc gitIn(p, args: string): string =
  ## p: folder the git command runs in
  result = captureGit("-C " & quoteShell(p) & " " & args).strip()

proc hasRemoteBranch(p, b: string): bool =
  result = gitRaw("-C " & quoteShell(p) &
    " rev-parse --verify --quiet refs/remotes/origin/" & b).exitCode == 0

proc pinBranch(p: string): string =
  ## p: submodule path; the branch whose newest commit it gets pinned to.
  var
    configured: string = gitRaw("config -f .gitmodules submodule." &
      submoduleName(p) & ".branch").output.strip()
    t: string = ""
  if configured.len > 0 and configured != ".":
    t = configured
  elif hasRemoteBranch(p, "main"):
    t = "main"
  elif hasRemoteBranch(p, "master"):
    t = "master"
  else:
    t = gitIn(p, "symbolic-ref --short refs/remotes/origin/HEAD").replace("origin/", "")
  result = t

proc pinToNewest(p: string) =
  ## p: submodule path; moves it to its pin branch's newest commit.
  var
    before: string = gitIn(p, "rev-parse --short HEAD")
    b: string = ""
  if gitIn(p, "status --porcelain --ignore-submodules=all --untracked-files=no").len > 0:
    # nested submodules are left out (the update below re-pins them), and so
    # are untracked files (a checkout never overwrites them, git refuses)
    stop(p & " has uncommitted work. Commit it inside the submodule first.")
  exec "git -C " & quoteShell(p) & " fetch --quiet --no-recurse-submodules origin"
  b = pinBranch(p)
  exec "git -C " & quoteShell(p) & " checkout --quiet --detach origin/" & b
  if wantsNested():
    exec "git -C " & quoteShell(p) & " submodule update --quiet --init --recursive"
  exec "git add " & quoteShell(p)
  echo "  " & p & "  " & before & " -> " & gitIn(p, "rev-parse --short HEAD") &
    "  (origin/" & b & ")"

sharedTask updateSubmodules, "Pin every submodule to the newest commit of its main branch":
  var
    P: seq[string] = submodulePaths()
  if P.len == 0:
    stop("No .gitmodules found - this repo has no submodules to update.")
  exec "git submodule update --quiet --init"
  for p in P:
    if not isGitlink(p):
      echo "  " & p & "  listed in .gitmodules but not a submodule, skipped"
    elif isFrozen(p):
      echo "  " & p & "  frozen, left as is"
    else:
      pinToNewest(p)
  # --ignore-submodules=none: a local `ignore = all` would hide a moved pin
  if captureGit("diff --cached --ignore-submodules=none --name-only -- " &
      P.join(" ")).strip().len == 0:
    echo "All submodules already sit on their newest commit."
  else:
    # .gitmodules goes along so a freshly added submodule never lands without it
    exec "git commit --quiet -m \"Pin submodules to newest main\" -- .gitmodules " & P.join(" ")
    echo "Committed the new pins. Push with `nimble autopush` or `git push`."

sharedTask submoduleStatus, "Show which commit every submodule is pinned to":
  exec "git submodule status --recursive"

proc gitlinkRev(p: string): string =
  ## p: submodule path; the full commit the parent repo pins it to, or "".
  var
    t: string = captureGit("ls-files -s -- " & quoteShell(p)).strip()
  result = ""
  if t.startsWith("160000 "):
    result = t.split(' ')[1]

proc pinnedLine(line: string): string =
  ## line: one line of flake.nix. A `git+…/<name>?rev=<40 hex>` URL gets the
  ## pin of submodules/<name>; every other line comes back unchanged.
  var
    a: int = line.find("git+")
    q: int = line.find("?rev=")
    name: string = ""
    rev: string = ""
  result = line
  if a < 0 or q < a or q + 5 + 40 > line.len:
    return
  name = line[a ..< q].split('/')[^1]
  rev = gitlinkRev("submodules/" & name)
  if rev.len == 40:
    result = line[0 ..< q + 5] & rev & line[q + 5 + 40 .. ^1]

sharedTask syncFlakePins, "Write each submodule's pinned commit into the matching flake.nix input":
  var
    before: string = ""
    O: seq[string] = @[]
  if not fileExists("flake.nix"):
    stop("No flake.nix in " & getCurrentDir() & ".")
  before = readFile("flake.nix")
  for line in before.split('\n'):
    O.add(pinnedLine(line))
  if O.join("\n") == before:
    echo "flake.nix already follows the submodule pins."
  else:
    writeFile("flake.nix", O.join("\n"))
    echo "flake.nix now follows the submodule pins. Lock it with `nix flake lock`."

sharedTask find, "Use local clones for submodules in parent folder":
  var
    P: seq[string] = submodulePaths()
    root: string = parentDir(getCurrentDir())
    localDir: string = ""
    name: string = ""
  if P.len == 0:
    stop("No .gitmodules found.")
  for p in P:
    localDir = joinPath(root, splitPath(p).tail).replace('\\', '/')
    name = submoduleName(p)
    if dirExists(localDir):
      exec "git config -f .gitmodules submodule." & name & ".url " & localDir
      exec "git config submodule." & name & ".url " & localDir
  exec "git submodule sync --recursive"
