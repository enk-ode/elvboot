===============================================================================
Environment System and Safety-First Design
===============================================================================

Every command of elebake generates shell text, and an interpreter decides
what happens to it: cat shows it, sh runs it. Which interpreter a function
gets is a variable, per function. Nothing else decides whether a command
acts.

-------------------------------------------------------------------------------
A command acts when typed; reading first
-------------------------------------------------------------------------------

The profile pins every function that acts to sh (sudo sh where root is
needed) and every function that reports to cat. A command therefore acts
when typed. To read first what one step would do, pin that function to
cat and take your pin away afterwards:

  elebake setintp stage_sign_key_bind cat
  elebake stage sign key bind <stage> <backend> <key>
  elebake unsetintp stage_sign_key_bind

A function without a pin gets the interpreter of its type. Terminal
functions get ELEBAKE_TERMINAL_INTERPRETER, shipped as cat: a new function
that nobody pinned shows its text and runs nothing.

-------------------------------------------------------------------------------
Variables are never implicit
-------------------------------------------------------------------------------

A variable the program reads is set, or the run stops. An unset variable is
never replaced by an invented value: the call ends with

  elebake: CRITICAL: variable <NAME> is not set.

and names the variable. No line of the program reads a variable with a
fallback.

Empty is not unset. A variable may be set and carry nothing; a comment or
blank first line in its file is the empty value.

A default has exactly one home: the first line of the variable's file in
template/environment/. Code carries no second copy of it.

After an update of elebake that brings a new variable, a database made
before it lacks the variable, and every call on it stops until the database
is brought to the template:

  elebake environment init <profile>

-------------------------------------------------------------------------------
Where a variable lives
-------------------------------------------------------------------------------

Each variable is a file: its value on line 1, its documentation below.

  .env/local/<VAR>            your override (setenv writes here, unsetenv
                              removes it)
  .env/default/<VAR>          what the profile installed (bootstrap,
                              environment init <profile>)
  template/environment/<VAR>  what elebake ships: the source of .env/default
                              and the environment of a call that has no
                              database (help, bootstrap)

A run reads .env/local, then .env/default. A variable that is only in the
template is not in force for a database; getenv says so.

  elebake printenv             the whole environment of a run
  elebake getenv <VAR>         one variable and the layer that answered
  elebake setenv <VAR> <value>
  elebake unsetenv <VAR>

Not settings: the variables a call takes from the shell that starts it and
hands to every step below it -- ELEBAKE_BASE (the database; without it
$HOME/.elebake/db), the trace and log files, the batch mode. A file
of such a name in .env is documentation and is passed over.

-------------------------------------------------------------------------------
Interpreters and pins
-------------------------------------------------------------------------------

The output of every function goes to an interpreter. It is found in this
order; the first that is set and not empty wins:

  1. ELEBAKE_INTERPRETER_<function><arity>     the pin of one form
  2. ELEBAKE_INTERPRETER_<function>            the pin of the function
  3. the interpreter of the function's type:
       terminal    (one underscore)     ELEBAKE_TERMINAL_INTERPRETER
       combinator  (two underscores)    ELEBAKE_COMBINATOR_INTERPRETER
       batch       (three underscores)  ELEBAKE_BATCH_COMBINATOR_INTERPRETER

A pin may be absent, because every pin has a default, and a constant one:
the interpreter of its type. Those three are settings like any other and
must be present.

The type's interpreter is a safety net, not the place where a command
declares its behaviour. Most users set the terminal interpreter to sh; a
command that merely relied on it would change with that choice. Commands
whose effect must not depend on it (help, bookkeeping, completion) carry
their own pin.

Why cat is safe: a terminal function writes its data as '# ' comment lines.
Under cat you read them; under sh they do nothing.

  elebake getintp <function>                 the interpreter in force
  elebake setintp <function> <interpreter>   pin it
  elebake unsetintp <function>               remove your pin

-------------------------------------------------------------------------------
Profiles, logs and traces
-------------------------------------------------------------------------------

A profile is a file template/environment/ELEBAKE_PROFILE_<NAME>. Its first
line lists the variables a database of that profile carries. A database must
carry every variable of its profile except pins; a call on one that does
not stops and names the variable.

Every call writes a log and a trace into .log/YYYY-MM-DD/
of the database.
ELEBAKE_RETENTION_DAYS_LOG and ELEBAKE_RETENTION_DAYS_TRACE say for how
many days; 0 turns the file off.
===============================================================================
