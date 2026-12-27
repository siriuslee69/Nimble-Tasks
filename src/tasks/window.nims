## ---------------------------------------------------------------------------
## window <- a program with a window of its own: Sindri writes it, Raven draws it
## ---------------------------------------------------------------------------
##
##   app.xml, app.css, app.nim ─▶ sindri window ─▶ Nim code for Raven ─▶ nim c
##                                                                         │
##        build/release/<package>_window  +  assets/  fonts/  beside it ◀──┘
##
## The three tasks exist only in a repo that names its screen BEFORE the include.
## Without that line nothing is registered, so a repo that wrote its own
## buildWindow keeps it:
##
##     const
##       windowEntry = "src/clients/window/app.xml"
##       windowStates = "evaluation/tests/window/states.mjs"    # optional, this is the default
##
##   buildWindow            the program
##   runWindow file.json    the same, then opened; the words behind it are handed on
##   testWindow             presses through every state without a screen, needs node;
##                          pictures: build/window/window/<state>.png
##
## Sindri: the clone beside the repo, else submodules/Sindri-UI. Its tool is
## built when it is not there yet.

proc sindriHome(): string =
  ## The folder of Sindri as a full path, or a stop that says what to type.
  result = firstExistingDir(["../Sindri-UI/src", "submodules/Sindri-UI/src"])
  if result.len == 0:
    stop("Sindri-UI not found beside this repo or in submodules/: git submodule update --init --recursive submodules/Sindri-UI")
  result = getCurrentDir() / result.parentDir

proc sindri(words: string) =
  ## words: what stands behind `sindri`, e.g. "check app.xml"
  var
    home: string = sindriHome()
    tool: string = home / "build" / exeName("sindri")
  if not fileExists(tool):
    exec nimCompiler() & " c -d:release --hints:off --warnings:off -o:" & quoteShell(tool) & " " &
      quoteShell(home / "src/sindri_ui/clients/cli/main.nim")
  exec quoteShell(tool) & " " & words

proc windowScreen(): string =
  ## The .xml of the window; stops when it is not there.
  result = overrideOf(windowEntry)
  if not fileExists(result):
    stop("windowEntry points at " & result & ", which does not exist. `sindri new` writes a screen to start from.")

proc windowProgram(): string =
  result = "build/release/" & exeName(packageTag() & "_window")

proc buildWindowProgram() =
  ## Pictures and fonts are looked for beside the program, so they move with it.
  var
    screen: string = windowScreen()
    name: string = splitFile(screen).name
    made: string = parentDir(screen) / "build" / name
  when defined(windows):
    stop("Raven has no window on Windows yet. There: sindri webui " & screen)
  buildCompanions()
  mkDir("build/release")
  sindri("window " & quoteShell(screen))
  for d in ["assets", "fonts"]:
    if dirExists(made / d):
      cpDir(made / d, "build/release/" & d)
  cpFile(made / name, windowProgram())
  exec "chmod +x " & quoteShell(windowProgram())
  echo "Built " & windowProgram()

sharedTask buildWindow, "Build the window (Sindri, drawn by Raven) for release":
  buildWindowProgram()

sharedTask runWindow, "Build and open the window: nimble runWindow file":
  var
    words: string = ""
  for p in calledParams()[1 .. ^1]:
    if p != "--":
      words.add(" " & quoteShell(p))
  buildWindowProgram()
  exec quoteShell(windowProgram()) & words

sharedTask testWindow, "Press through the window without a screen: build/window/window/*.png":
  var
    states: string = overrideOf(windowStates)
  if states.len == 0:
    states = "evaluation/tests/window/states.mjs"
  if not fileExists(states):
    stop("No list of states at " & states & ". How one looks: Sindri-UI/tools/sides.mjs, top of the file.")
  sindri("check " & quoteShell(windowScreen()))
  exec "node " & quoteShell(sindriHome() / "tools/sides.mjs") & " " & quoteShell(windowScreen()) & " " &
    quoteShell(states) & " build/window"
