#lang scribble/manual

@(require (for-label (except-in racket/base sha256-bytes)
                     racket/contract/base
                     rivet
                     rivet/app-info
                     rivet/backend
                     rivet/chart
                     rivet/distribution
                     rivet/keel
                     rivet/protocol
                     rivet/resources
                     rivet/share-watch
                     rivet/system
                     rivet/testing))

@title[#:tag "rivet"]{Rivet: First-Party Native Desktop Applications with Racket}
@author{TurLamAI}

Rivet is a native desktop application foundation that keeps application logic
in Racket while using WinUI 3 on Windows, SwiftUI/AppKit on macOS, and GTK4 on
Linux. It embeds
Racket CS in the native process and generates typed native clients from Racket
RPC, event, and state declarations. Rivet is not a WebView wrapper and does not
introduce a cross-platform widget DSL.

@section{Installation}

Install the published package with the @exec{raco} executable from the Racket
CS installation that applications should embed:

@commandline{raco pkg install --auto rivet}

Create and run a starter application:

@commandline{raco rivet new hello}
@commandline{cd hello}
@commandline{raco rivet inspect --json}
@commandline{raco rivet doctor}
@commandline{raco rivet dev}

The generated project contains a Racket backend plus the current platform's
first-party native host. Use @exec{raco rivet doctor} before the first native
build to identify missing platform tools.

@section{Architecture and Module Boundaries}

The public libraries are deliberately split into four explicit boundaries:

@itemlist[
 @item{@racketmodname[rivet] defines application RPCs, events, shared state,
       RVT1 framing, and the embedded backend server.}
 @item{@racketmodname[rivet/keel] projects Rivet declarations into the shared,
       transport-neutral Keel application schema.}
 @item{@racketmodname[rivet/system] provides opt-in operating-system services
       through a native adapter installed by the WinUI or AppKit host.}
 @item{@racketmodname[rivet/distribution] provides opt-in release and update
       primitives. It is independent of RVT1 and the embedded runtime
       lifecycle.}]

Requiring @racketmodname[rivet] does not eagerly load the system or
distribution layers.

@section[#:tag "capability-sourcing"]{Finding and Integrating Missing Capabilities}

Rivet applications are not limited to modules implemented inside this
repository. Start with Racket's standard libraries and Package Catalog, then
choose the narrowest maintainable integration boundary:

@itemlist[
 @item{Use a maintained Racket package for portable application logic. Inspect
       installed packages with @exec{raco pkg show}, package metadata with
       @exec{raco pkg catalog-show --modules} and local documentation with
       @exec{raco docs}.}
 @item{Keep UI, lifecycle, accessibility, device, and operating-system services
       in the WinUI, SwiftUI/AppKit, or GTK native host.}
 @item{Use @tt{ffi/unsafe} behind a small checked Racket module when
       a stable C ABI requires frequent in-process calls. Explicitly own
       pointers, callbacks, threads, ABI checks, and native-library packaging.}
 @item{Use @racket[subprocess] or @racket[system*] for coarse-grained tools.
       Pass an executable and argument vector instead of constructing a shell
       command; add timeouts, bounded and concurrently drained output,
       cancellation, exit checks, version probes, packaging, and license
       verification.}
 @item{Reserve a sidecar for persistent or streaming runtimes, unstable ABIs,
       or required crash isolation. Own authentication, version negotiation,
       resource limits, lifecycle, recovery, distribution, and offline
       behavior.}]

Generated projects repeat this decision order in @filepath{AGENTS.md}, and
@exec{raco rivet inspect --json} exposes it as structured
@tt{capability-sourcing} data. Every external capability must also pass license,
Racket CS, platform/architecture, deterministic installation, failure-path,
packaged dependency-closure, and clean-machine checks.

@section{Application Backend}

@defmodule[rivet]
@defmodule[rivet/backend]

The backend declaration and serving surface is also available without the
aggregate module as @racketmodname[rivet/backend]; require whichever is
smaller for the application.

@subsection{RPCs, Events, State, Records, and Enums}

State descriptors and the registry records behind RPCs, Events, Records, and
Enums are intentionally opaque. Applications declare them with the forms in
this section; code generators consume the immutable @racket[backend-schema]
snapshot instead of depending on mutable runtime representation.

The type names in declarations are schema grammar, not Racket variables or
runtime descriptor values. They are interpreted only inside the declaration
forms below. This keeps application code honest: use ordinary Racket
predicates and contracts for runtime values, and use the generated Keel schema
when a tool needs to inspect the application contract.

@defform[(define-rpc (name [arg : type] ... : result-type) body ...)]{
Defines a Racket procedure named @racket[name] and registers it as an RPC for
generated Swift, C++, and Kotlin clients. Supported schema types are @racket[String],
@racket[Int64], @racket[Bool], @racket[Bytes], @racket[Void], @racket[Any],
@racket[(List type)], @racket[(Optional type)], and names introduced by
@racket[define-record] or @racket[define-enum]. The result is validated before
it is placed on the wire.}

@defform[(define-record name ([field : field-type] ...))]{
Defines a constructor named @racket[name] and registers an ordered, typed
Record schema. Records generate Swift and C++ structs plus Kotlin data classes
and use an RVT1 List in field declaration order.}

@defproc[(record-ref [value any/c] [field (or/c symbol? string?)]) any/c]{
Returns a named field from a value constructed by @racket[define-record].}

@defform[(define-enum name (case ...))]{
Defines a constructor named @racket[name] and registers a closed, ordered set
of cases. The constructor accepts a case symbol or string. Generated Swift uses
a raw-value enum; generated C++ uses @tt{enum class}; generated Kotlin uses an
@tt{enum class} with the wire name; RVT1 carries the stable case name as a
String.}

@defproc[(enum-case [value any/c]) symbol?]{
Returns the case symbol from a value constructed by @racket[define-enum].}

@defform[(define-event name : type)]{
Registers an event and defines @racket[name] as a one-argument procedure that
emits a validated event value while a Rivet server is active. Omitting the type
uses @racket[Any]. Event payloads cannot have type @racket[Void].}

@defform[(define-state name : type initial-value)]{
Creates and registers a shared state value. Native clients can read and set the
state through generated APIs, and successful changes emit Rivet's reserved
state event. State values cannot have type @racket[Void].}

@defproc[(emit-event! [name (or/c symbol? string?)] [value any/c]) void?]{
Emits an already registered event value on the active server connection. Inside
a request it prefers that request's server. On an independent worker thread it
uses the unique active server, and errors only when no server is active or when
more than one is active and the destination would be ambiguous.}

@defproc[(state? [value any/c]) boolean?]{Reports whether @racket[value] is an
opaque State descriptor produced by @racket[define-state].}

@defproc[(state-ref [state state?]) any/c]{Returns the current state value.}

@defproc[(state-set! [state state?] [value any/c]) void?]{
Validates and atomically commits a state value, then admits its native event in
the same update order. A worker created outside the server's parameterization
also emits to the one active Rivet server. If multiple servers are active and
no server-owned emitter is selected, an ambiguous update fails before mutation.
Without an active server, this remains a local State update.}

@racketblock[
(require rivet)

(define-rpc (greet [name : String] : String)
  (string-append "Hello, " name))

(define-event notification : String)
(define-state signed-in? : Bool #f)]

@subsection{Keel Schema Projection}

@defmodule[rivet/keel]

Keel is the transport-neutral application contract shared by Rivet and Glaze.
These adapters expose the same application model without moving RVT1 framing,
native client generation, embedding, or UI ownership out of Rivet.

@defproc[(backend-schema->app-schema [schema hash?]
                                     [#:id id string?]
                                     [#:revision revision exact-nonnegative-integer? 1])
         any/c]{
Converts an immutable @racket[backend-schema] snapshot into a validated Keel
@racketidfont{app-schema?}. Rivet @racket[Void] maps to Keel
@racketidfont{Unit}, @racket[Any] to @racketidfont{Value}, and named Records
and Enums to references. RVT1 v1 Error frames
carry diagnostic strings rather than typed application errors, so projected
commands intentionally publish an empty error-code list.
}

@defproc[(current-backend-app-schema [#:id id string?]
                                     [#:revision revision exact-nonnegative-integer? 1])
         any/c]{
Projects the declarations currently registered in the backend.
}

@subsection{Serving an Embedded Connection}

@defproc[(serve [in input-port?]
                [out output-port?]
                [#:max-pending-requests max-pending-requests exact-positive-integer? 1024]
                [#:max-outgoing-frames max-outgoing-frames exact-positive-integer? 64]
                [#:diagnostic-sink diagnostic-sink procedure? void])
         void?]{
Runs the RVT1 backend over binary ports. Requests execute concurrently within
the configured bound, while outgoing responses and events use bounded
backpressure.}

@defproc[(serve-fds [input-fd exact-integer?]
                    [output-fd exact-integer?]
                    [#:max-pending-requests max-pending-requests exact-positive-integer? 1024]
                    [#:max-outgoing-frames max-outgoing-frames exact-positive-integer? 64]
                    [#:diagnostic-sink diagnostic-sink procedure?
                                       (current-rivet-diagnostic-sink)])
         void?]{
Adapts native file descriptors to binary ports, calls @racket[serve], and
closes both adapted ports on exit. A backend failure is reported to
@racket[diagnostic-sink] and does not escape: the embedded host owns
supervision and process teardown.}

@defparam[current-rivet-diagnostic-sink sink procedure?]{
Receives each structured diagnostic record emitted by the backend. The
default discards records: embedded desktop processes do not necessarily own
a console, and the first stderr write from a Windows GUI-subsystem process
can allocate a visible console window. Applications that want backend
diagnostics install a sink backed by their structured logger; records use
the @tt{rivet.diagnostic.v1} schema.}

@defproc[(backend-schema) hash?]{Returns one immutable, data-only snapshot with
@racket['rpcs], @racket['events], @racket['states], @racket['records], and
@racket['enums] entries. This is the supported reflection boundary for code
generation and tooling; registry structs and mutable State cells are private.}

@defproc[(rpc-schema) list?]{Returns the registered RPC schema used by code generation.}
@defproc[(event-schema) list?]{Returns the registered event schema.}
@defproc[(state-schema) list?]{Returns the registered state schema.}
@defproc[(record-schema) list?]{Returns the registered Record schema.}
@defproc[(enum-schema) list?]{Returns the registered Enum schema.}

@subsection{In-Process Backend Bridge}

@defmodule[rivet/bridge]

The client half of @racket[serve] for hosts that embed the backend as a child
process over a pipe pair (a Glaze shell, a test harness, any supervisor). The
transport owns lifecycle and framing only; argument and result meaning stays
with the product schema through a bridge codec. Extracted from Podlens so
every embedding product shares one implementation (turlamai-labs/glaze#159).

@defproc[(start-bridge! [start-proc (-> (values thread? input-port? output-port?))])
         void?]{
Calls @racket[start-proc] under a fresh child custodian, performs the RVT1
hello handshake, and starts the reader thread that demultiplexes responses,
errors, and events. The caller creates the subprocess and its waiter thread
under the current custodian; the bridge closes ports and shuts the custodian
down on @racket[stop-bridge!].}

@defproc[(stop-bridge!) void?]{
Sends the shutdown frame, closes both ports, and shuts down the child
custodian. Idempotent; safe to call before any start.}

@defproc[(bridge-call [name (or/c string? symbol?)] [arg any/c] ...)
         (values any/c any/c)]{
One RPC over the wire. Returns @racket[(values result #f)] on success or
@racket[(values #f error)] on a backend error frame; a dead backend or a
timeout raises. Arguments and results are wire-level jsexpr — apply a bridge
codec for product meaning.}

@defproc[(bridge-alive?) boolean?]{
Whether the backend waiter thread is still running.}

@defproc[(set-bridge-event-handler! [proc procedure?]) void?]{
Installs the event callback. It receives the decoded event payload shaped
@racket[(list event-name value)], exactly as the RVT1 event frame carries it.}

@defproc[(make-bridge-codec [schema jsexpr?]) bridge-codec?]{
Builds a schema-driven app-value codec from the product's rivet schema
(as written by @tt{raco rivet schema write}: @racket['rpcs],
@racket['records], @racket['enums] lists of named entries). JSON-side
conventions: camelCase object keys, explicit null for absent optionals,
base64 strings for @tt{Bytes}; wire-side conventions: records are
field-ordered lists in schema declaration order and @racket[void] marks
absent optionals. Enums project as record kinds and validate against their
case list.}

@defproc[(bridge-codec? [v any/c]) boolean?]{Recognizes a bridge codec.}

@defproc[(bridge-codec-encode [c bridge-codec?] [name symbol?] [args hash?])
         list?]{
Encodes a camelCase JSON argument object into the wire argument list;
missing keys mean absent and scalar mismatches raise.}

@defproc[(bridge-codec-decode [c bridge-codec?] [name symbol?] [result any/c])
         jsexpr?]{
Decodes a wire result into camelCase JSON (records become objects,
@racket[void] becomes null, @tt{Bytes} become base64 strings).}

@defproc[(bridge-codec-bad-param-error [c bridge-codec?] [name symbol?] [detail any/c])
         jsexpr?]{
Builds the product-side @tt{bad-param} structured error for argument
validation failures before they reach the wire.}

@subsection{RVT1 Framing and the Value Codec}

@defmodule[rivet/protocol]

Applications normally reach the wire through @racket[serve] and generated
clients. This module is the framing layer underneath: it is public because
debuggers, protocol fuzzers, and alternative transports consume exactly the
same bytes, and because the transport limits are the contract between an
application backend and its host.

Every frame carries the @tt{RVT1} magic, the protocol version, a message
type, an unsigned 64-bit identifier, and a payload. Payloads use a small
tagged value codec that covers the RVT1 value grammar; framing and the
value codec are independent so later grammar revisions cannot change
transport semantics.

@defstruct*[frame ([type exact-integer?]
                   [id exact-nonnegative-integer?]
                   [payload bytes?])]
           #:transparent] {
One wire frame. @racket[type] is one of the @racket[message:]hello
through @racket[message:shutdown] constants, and @racket[id] ranges from
@racket[0] through @math{2^64-1}.}

@defproc[(write-frame [f frame?]
                      [out output-port? (current-output-port)])
         void?]{
Validates the message type, identifier, and payload length, then writes the
frame. Overlong payloads and out-of-range identifiers are rejected before
any bytes reach the port.}

@defproc[(read-frame [in input-port? (current-input-port)])
         (or/c frame? eof-object?)]{
Reads exactly one frame, validating its version, type, identifier, and
payload length. Returns @racket[eof] at a clean stream boundary.}

@defproc[(encode-value [value any/c]) bytes?]{
Encodes one value using the RVT1 tagged value codec. Depth, node count, and
encoded size are bounded; use @racket[Bytes] instead of huge Lists for bulk
data, because a flat List inside one legal frame can still expand to far
more memory as decoded objects.}

@defproc[(decode-value [payload bytes?]) any/c]{
Decodes bytes produced by @racket[encode-value]. Malformed tags, excessive
depth, and excessive node counts are rejected instead of allocating.}

@defthing[protocol-version exact-nonnegative-integer? #:value 1]{
The RVT1 protocol version written into every frame and enforced on read.}

@defthing[max-frame-payload-size exact-nonnegative-integer? #:value 67108864]{
The largest accepted frame payload: 64 MiB.}

@defthing[max-value-depth exact-positive-integer? #:value 64]{
The maximum nesting depth accepted by the value codec.}

@defthing[max-value-nodes exact-positive-integer? #:value 262144]{
The maximum number of value nodes, including the root, decoded or encoded
per payload.}

@defthing[message:hello exact-positive-integer? #:value 1]{
The backend greeting message type, sent by the backend before it reads any
request. The native host must observe it before sending a request.}
@defthing[message:request exact-positive-integer? #:value 2]{
A client request; the identifier correlates it with a response.}
@defthing[message:response exact-positive-integer? #:value 3]{
A successful reply to a @racket[message:request].}
@defthing[message:error exact-positive-integer? #:value 4]{
A failure reply carrying a diagnostic string.}
@defthing[message:event exact-positive-integer? #:value 5]{
A backend-pushed event.}
@defthing[message:cancel exact-positive-integer? #:value 6]{
Cancels a pending request by identifier.}
@defthing[message:shutdown exact-positive-integer? #:value 7]{
Requests orderly backend shutdown.}

@subsection{Test-only HTTP helpers}

@defmodule[rivet/testing]

Test-only helpers for exercising code that performs HTTP. They are stable
enough for product tests but are not a production HTTP server.

@defproc[(ephemeral-http-listener [first-port exact-nonnegative-integer? 18432]
                                  [count exact-positive-integer? 512]
                                  [#:backlog backlog exact-positive-integer? 16]
                                  [#:host host string? "127.0.0.1"])
         (values exact-nonnegative-integer? tcp-listener?)]{
Probes a bounded loopback port range and returns the first free port with
its listener, so tests never hardcode ports. Raises when no port in the
range is free.}

@defstruct*[fake-request ([method symbol?]
                          [path string?]
                          [headers (listof (cons/c string? string?))]
                          [body bytes?])]{
One deterministic request handed to a fake handler.}

@defproc[(serve-http! [listener tcp-listener?]
                      [handler procedure?])
         void?]{
A minimal sequential HTTP/1.1 fake: accepts one connection at a time,
parses the request line, headers, and a declared Content-Length body, hands
a @racket[fake-request] to @racket[handler], and writes back
@racket[(cons status-line response-bytes)] with @tt{Connection: close}. Run
it on a thread; killing the thread stops the fake.}

@subsection{Application resources}

@defmodule[rivet/resources]

Locates the read-only application resource directory staged by the build.
The same API answers for development layouts, installed .app bundles,
MSI installs, and Linux prefix layouts, so backends never hardcode
platform resource paths.

@defparam[current-resource-root root (or/c #f path-string?)]{
Overrides resource discovery, for hosts with a non-standard layout. When
unset, @racket[resource-root] searches the locations derived from the
current executable.}

@defproc[(resource-root) path?]{
Returns the existing resource root, checking a configured or derived
location. Raises when no candidate directory exists, so a mis-staged
application fails at startup instead of at first use.}

@defproc[(resource-path [piece path-string?] ...) path?]{
Builds a path inside the resource root. Components must be relative and
must not contain @litchar{.} or @litchar{..} segments; traversal attempts
are rejected.}

@section[#:tag "native-state"]{Native State Management}

Declare shared state with @racket[define-state] in the Racket backend. The
backend owns authoritative values; native controls display a projection of
those values, not a second independent database. Use a backend RPC for atomic
business operations, rather than composing separate state reads and writes.

@subsection{Generated typed state keys}

In @filepath{rivet.rktd}, set @tt{cpp-state-keys} or @tt{swift-state-keys} to
@racket[#t] to generate typed native state keys. An absent setting is treated
as @racket[#f]. The Swift target must import a version of RivetUI containing
the state API; the C++ target must use the matching runtime headers.

@commandline{raco rivet generate}
@commandline{raco rivet generate --check}

For a state named @tt{counter} with schema type @racket[Int64], the
generated Swift key is @tt{RivetStates.counter}; the generated C++ factory
is @tt{rivet_app::state_key_counter()}. These reuse the schema codecs,
including record, enum, list and optional types. The wire protocol is
unchanged. Generation does not subscribe to events or initiate RPCs.

@subsection{Native ownership and lifecycle}

Swift hosts can use @tt{RivetStateStore}, @tt{RivetStateKey},
@tt{RivetStateEditor}, and @tt{RivetStateEventRelay} from RivetUI. C++ hosts
can use @tt{StateProjection}, @tt{StateKey}, @tt{StateEditor}, and
@tt{StateEventRelay} from the headers under @filepath{runtime/include/rivet}.
These are native APIs, not Racket bindings.

@itemlist[
 @item{Own the projection on the native UI thread (the main actor in Swift).
       Refresh initial values explicitly before enabling editable controls.}
 @item{Forward state events through an ordered, bounded relay. Transport
       callbacks must not access native controls directly.}
 @item{Treat pending activity separately from cached values. A newer local
       operation or event can supersede an earlier pending response.}
 @item{Distinguish an unloaded key from a loaded optional null. A loaded
       value of the wrong type is an error, not an absent value.}
 @item{Close the event relay before resetting the projection and stopping
       the transport. An overflow requires a new relay and refreshed state.
       Reset is not cancellation or rollback of remote operations.}]

Local response suppression is not a distributed revision protocol. Relay
ordering does not establish a total order with independently scheduled RPC
continuations. Keep transactional invariants in the backend. Editable
controls should retain a local draft, submit explicitly, and handle failures
without discarding unsaved edits.

See the repository's
@hyperlink["https://github.com/turlamai/rivet/blob/main/docs/swift-state-store.md"]{Swift observable state guide}
and the
@hyperlink["https://github.com/turlamai/rivet/blob/main/docs/configuration.md"]{project configuration reference}
for integration details.

@section{Real-Time Chart Series}

@defmodule[rivet/chart]

The chart data plane keeps time-series state on the Racket side and exports
it in the two shapes native chart widgets consume: the recent-window pull
(an ordinary typed RPC built from @racket[chart-series-window]) and the
high-rate append push (a @racket[bytes?] batch carried by an application
event). Samples are @racket[(cons timestamp-nanoseconds value)] pairs of
exact integers; Rivet's typed surface is integer-native by design, and
measurement domains (ns offsets, ps offsets, ppm drift) stay exact instead
of losing precision to floating point.

The batch layout is a cross-language contract with the portable C++ decoder
in @filepath{runtime/include/rivet/chart_batch.hpp} and the Swift decoder
in RivetUI; the three implementations are pinned by shared golden bytes in
their test suites. @secref["top"] links the full convention guide.

@defproc[(make-chart-series [id string?]
                            [#:capacity capacity (integer-in 1 16777216) 16384])
         chart-series?]{
Creates a series ring buffer. Capacity is the retained sample count, from 1
through 2^24 (16,777,216); when the ring overflows, the oldest samples are
evicted and the drop is reported through @racket[chart-series-dropped] and
through the next batch's absolute first index.}

@defproc[(chart-series? [value any/c]) boolean?]{
Predicate for chart series values.}

@defproc[(chart-series-append! [series chart-series?]
                               [samples (listof (cons/c exact-nonnegative-integer?
                                                        exact-integer?))])
         void?]{
Appends @racket[(ts . value)] samples in order. Timestamps must be strictly
increasing within the call and against the series tail; a reordered feed
corrupts window slicing and host index accounting, so it raises instead of
silently reordering.}

@defproc[(chart-series-window [series chart-series?]
                              [span-ns (or/c #f exact-nonnegative-integer?)])
         (listof (cons/c exact-nonnegative-integer? exact-integer?))]{
Newest-last list of live samples no older than the newest timestamp minus
@racket[span-ns]; @racket[#f] returns the whole live ring. This is the
initial-paint and gap-recovery pull behind an ordinary typed RPC.}

@defproc[(chart-series-drain-batch! [series chart-series?]) bytes?]{
Returns one batch with every sample appended since the previous drain.
The header's absolute first index lets a host that fell behind detect ring
eviction and re-pull the window.}

@defproc[(chart-series-latest [series chart-series?])
         (or/c #f (cons/c exact-nonnegative-integer? exact-integer?))]{
The newest sample, or @racket[#f] when the series is empty.}

@defproc[(chart-series-count [series chart-series?]) exact-nonnegative-integer?]{
Number of live samples retained by the ring.}

@defproc[(chart-series-capacity [series chart-series?]) exact-positive-integer?]{
The ring capacity fixed at creation.}

@defproc[(chart-series-appended [series chart-series?]) exact-nonnegative-integer?]{
Total samples ever appended; the absolute index space hosts track.}

@defproc[(chart-series-dropped [series chart-series?]) exact-nonnegative-integer?]{
Live samples evicted from the ring before being drained.}

@defproc[(chart-series-id [series chart-series?]) string?]{
The series identifier hosts render against.}

@defproc[(chart-series-reset! [series chart-series?]) void?]{
Clears samples and the absolute index space.}

@defproc[(chart-batch-encode
          [samples (listof (cons/c exact-nonnegative-integer? exact-integer?))]
          [first-index exact-nonnegative-integer? 0])
         bytes?]{
Encodes samples as a chart batch: little-endian u32 magic, u32 count, i64
absolute first index, then count times (i64 timestamp-ns, i64 value).}

@defproc[(chart-batch-decode [batch bytes?])
         (values (listof (cons/c exact-nonnegative-integer? exact-integer?))
                 exact-nonnegative-integer?)]{
Decodes a chart batch, validating magic and declared lengths. Raises on
malformed input.}

@defproc[(chart-batch-sample-count [batch bytes?]) exact-nonnegative-integer?]{
The sample count declared in the batch header.}

@defproc[(chart-batch-first-index [batch bytes?]) exact-nonnegative-integer?]{
The absolute first index declared in the batch header.}

@defthing[chart-batch-magic exact-nonnegative-integer?]{
The RVC1 magic a decoder must verify before trusting a batch
(@racket[ #x52564331]).}

@section{Application Identity}

@defmodule[rivet/app-info]

@defstruct*[app-info
            ([name string?]
             [display-name string?]
             [version string?]
             [build exact-positive-integer?]
             [identifier string?]
             [release-channel symbol?])]
            #:transparent] {
Represents the release identity staged from @filepath{rivet.rktd}.}

@defproc[(current-app-info) app-info?]{Reads and validates the identity for the running application.}
@defproc[(app-name) string?]{Returns the configured project name.}
@defproc[(app-display-name) string?]{Returns the user-visible application name.}
@defproc[(app-version) string?]{Returns the application release version.}
@defproc[(app-build) exact-positive-integer?]{Returns the application build number.}
@defproc[(app-identifier) string?]{Returns the application/bundle identifier.}
@defproc[(app-release-channel) symbol?]{Returns @racket['stable], @racket['beta], or @racket['dev].}

The build writes @filepath{rivet-app-info.rktd} into the application resource
root on every platform. The procedures fail explicitly when that generated
file is absent or malformed, so update checks cannot silently use a stale
hardcoded fallback.

@section{Network Shares}

@defmodule[rivet/share-watch]

On Windows, a filesystem call that parks on a mapped-but-disconnected SMB
share blocks the single OS thread that runs every Racket thread, freezing the
engine and every RPC. Reachability therefore comes from the redirector's
state table (parameterless @exec{net use}), and directory scans run in a
@racket[place] so a stalled share can stall only the worker.

@defstruct*[share-entry ([name string?]
                         [path path?]
                         [directory? boolean?]
                         [size exact-nonnegative-integer?]
                         [modify-seconds exact-nonnegative-integer?])]{
One entry returned by @racket[share-directory-snapshot].}

@defstruct*[share-state ([status symbol?]
                         [entries (vectorof share-entry?)])]{
The result of a share scan. The status is @racket['ok], @racket['unreachable],
@racket['missing], @racket['timeout], @racket['unsupported], or
@racket['error].}

@defproc[(share-state-ok? [state share-state?]) boolean?]{
Returns true when the scan succeeded.}

@defproc[(mapped-drive-status [path path-string?]) symbol?]{
Returns the redirector status for the drive containing @racket[path]:
@racket['ok], @racket['reconnecting], @racket['unavailable],
@racket['disconnected], @racket['connecting], @racket['other],
@racket['not-mapped], or @racket['unknown] for a UNC path. The probe reads the
local state table and never opens the share.}

@defproc[(share-reachable? [path path-string?]) boolean?]{
Returns true for a healthy mapped drive, a local path, and a UNC path whose
reachability is decided by the scan timeout.}

@defproc[(share-directory-snapshot [path path-string?]
                                   [#:timeout timeout real? 5.0]) share-state?]{
Lists @racket[path] in a worker place and waits at most @racket[timeout]
seconds. A timeout kills the worker and returns @racket['timeout]; a mapped
drive whose state is not @racket['ok] returns @racket['unreachable] without
touching the share.}

@defproc[(start-share-watcher [path path-string?]
                              [#:interval interval real? 5.0]
                              [#:timeout timeout real? 5.0]
                              [#:on-change on-change
                               (-> share-state? any/c) void]) share-watcher?]{
Polls @racket[path] and calls @racket[on-change] whenever the status or the
entry set changes. The first callback carries the initial state.}

@defproc[(share-watcher? [value any/c]) boolean?]{
Recognizes a running or stopped share watcher.}

@defproc[(share-watcher-state [watcher share-watcher?]) share-state?]{
Returns the most recent scan state.}

@defproc[(share-watcher-stop! [watcher share-watcher?]) void?]{
Stops the watcher thread. Safe to call from its own callback.}

@section{System Services}

@defmodule[rivet/system]

Generated native hosts call the first-party Swift/C++ system libraries
directly; they do not install Racket procedures across the RVT1 boundary.
Racket-side providers, headless tools, and tests may parameterize
@racket[current-system-adapter] with a deterministic adapter. The default
adapter fails closed instead of silently pretending that an operating-system
action succeeded.

@defstruct*[system-adapter
            ([name symbol?]
             [capabilities list?]
             [acquire-single-instance procedure?]
             [register-activation-handler procedure?]
             [show-notification procedure?]
             [set-tray-menu procedure?]
             [set-autostart procedure?]
             [autostart-enabled procedure?]
             [secure-store-set procedure?]
             [secure-store-ref procedure?]
             [secure-store-remove procedure?]
             [install-crash-hook procedure?])]{
Defines the operations supplied by a Racket-side provider or a test double.
Native hosts expose equivalent platform APIs in their native system library.}

@defparam[current-system-adapter adapter system-adapter?]{
The adapter used by all system-service convenience procedures.}

@defproc[(settings-store? [value any/c]) boolean?]{
Recognizes an opaque, synchronized JSON-backed preferences store. Its path,
lock, and cached data are private so updates cannot bypass the atomic public
operations. Transactions refresh under an in-process and operating-system
lock, and returned JSON trees are deeply immutable.}

@defparam[current-rivet-log-sink sink procedure?]{
Receives each structured log record. The default writes JSON to the current
error port.}

@defparam[current-rivet-crash-reporter reporter procedure?]{
Receives a structured crash record and its exception. The default is a no-op.}

@defproc[(system-capabilities) list?]{Returns capability symbols advertised by the active adapter.}
@defproc[(acquire-single-instance! [application-id string?] [activation any/c]) any/c]{
Acquires the application instance lock or forwards activation data to the
existing instance, according to the native adapter.}
@defproc[(register-activation-handler! [handler procedure?]) any/c]{
Registers the handler for deep links, file associations, and forwarded
secondary-instance activation.}
@defproc[(show-system-notification! [title string?]
                                    [body string?]
                                    [#:tag tag (or/c #f string?) #f]) any/c]{
Displays an operating-system notification.}
@defproc[(set-tray-menu! [items list?]) any/c]{Configures a platform tray or menu-bar menu.}
@defproc[(set-autostart! [enabled? boolean?]) any/c]{Enables or disables login startup.}
@defproc[(autostart-enabled?) boolean?]{Reports the current login-startup state.}
@defproc[(secure-store-set! [service string?] [account string?] [secret bytes?]) any/c]{
Stores a secret through the platform credential service.}
@defproc[(secure-store-ref [service string?] [account string?] [default any/c #f]) any/c]{
Reads a secret, returning @racket[default] when no value is present.}
@defproc[(secure-store-remove! [service string?] [account string?]) any/c]{Removes a stored secret.}
@defproc[(install-crash-hook! [handler procedure?]) any/c]{
Installs the platform-native crash handler. When the process fails, the
handler receives a structured crash record; pair it with
@racket[current-rivet-crash-reporter] to route the Racket-side record the
same way.}

@subsection{Settings and Diagnostics}

@defproc[(make-settings-store [path path-string?]) settings-store?]{
Loads an atomic JSON-backed settings store.}
@defproc[(settings-ref [store settings-store?] [key (or/c symbol? string?)] [default any/c #f]) any/c]{
Reads a setting.}
@defproc[(settings-set! [store settings-store?] [key (or/c symbol? string?)] [value any/c]) any/c]{
Persists a setting using atomic file replacement.}
@defproc[(settings-remove! [store settings-store?] [key (or/c symbol? string?)]) void?]{
Removes a persisted setting.}
@defproc[(settings-snapshot [store settings-store?]) hash?]{Returns the current immutable settings hash.}

@defproc[(rivet-log [level (or/c 'debug 'info 'warning 'error 'critical)]
                    [event any/c]
                    [#:fields fields hash? (hasheq)])
         hash?]{
Sends a structured record to @racket[current-rivet-log-sink] and returns it.}
@defproc[(call-with-crash-reporting [thunk (-> any/c)]
                                    [#:context context hash? (hasheq)]) any/c]{
Reports an uncaught Racket exception through
@racket[current-rivet-crash-reporter], then re-raises it.}

@defproc[(make-crash-file-reporter [path path-string?]
                                    [#:max-bytes max-bytes exact-positive-integer? (* 1024 1024)]
                                    [#:max-files max-files exact-positive-integer? 3])
         (-> hash? any/c void?)]{
Returns a value for @racket[current-rivet-crash-reporter] that writes the
structured crash record plus the exception message to a bounded JSONL file.
Native fatal signals remain the platform adapter's responsibility.}

@defproc[(make-rotating-log-sink [path path-string?]
                                 [#:max-bytes max-bytes exact-positive-integer? (* 5 1024 1024)]
                                 [#:max-files max-files exact-positive-integer? 3]
                                 [#:permissions permissions exact-positive-integer? #o600]
                                 [#:on-error on-error procedure? void])
         (-> hash? void?)]{
Returns a file sink for @racket[current-rivet-log-sink]. Each record is one
JSON object per line; before a record would exceed @racket[max-bytes] the
active file rotates, and at most @racket[max-files] archives are retained
(@filepath{.1} is newest). Appends are serialized per sink, the parent
directory is created, and Unix permissions are set on the active file.
I/O failures go to @racket[on-error] instead of escaping the logger. The sink
does not redact application fields; keep secrets out of log records.}

@section{Distribution and Secure Updates}

@defmodule[rivet/distribution]

The updater treats HTTPS as transport protection, not as its root of trust.
Manifests are independently signed with Ed25519 and bind the application ID,
version, channel, rollout, rollback policy, artifact byte size, SHA-256 digest,
platform, and architecture.

@defstruct*[update-artifact
            ([platform symbol?]
             [architecture symbol?]
             [url string?]
             [sha256 string?]
             [size exact-nonnegative-integer?]
             [installer symbol?]
             [arguments (listof string?)]
             [component (or/c #f symbol?)])]{
Describes one installer artifact bound into the signed manifest. The
component discriminates several installables built from one release
(@racket['app], @racket['cli], or @racket['tool]); @racket[#f] keeps the
legacy single-artifact shape.}

@defstruct*[update-manifest
            ([application-id string?]
             [version string?]
             [build exact-positive-integer?]
             [channel symbol?]
             [published-at string?]
             [minimum-version string?]
             [previous-version (or/c #f string?)]
             [rollback-allowed? boolean?]
             [rollout exact-nonnegative-integer?]
             [artifacts (listof update-artifact?)])]{
Represents the parsed payload covered by an Ed25519 signature.}

@defstruct*[updater-config
            ([application-id string?]
             [current-version string?]
             [channel symbol?]
             [platform symbol?]
             [architecture symbol?]
             [public-key any/c]
             [expected-key-id (or/c #f string?)]
             [rollout-bucket exact-nonnegative-integer?]
             [maximum-download-bytes exact-positive-integer?]
             [component (or/c #f symbol?)])]{
Holds local identity, trust, rollout, and resource-limit policy. The
component selects between several installables on the same platform; a
config without one matches component-less artifacts only.}

@defstruct*[update-candidate
            ([manifest update-manifest?]
             [artifact update-artifact?])]{
Pairs an accepted manifest with its current-platform artifact.}

@defstruct*[install-plan
            ([candidate update-candidate?]
             [downloaded-path path-string?]
             [backup-path (or/c #f path-string?)]
             [install procedure?]
             [restart procedure?]
             [rollback procedure?])]{
Contains the verified artifact and platform-owned lifecycle callbacks.}

@defstruct*[updater-settings-adapter
            ([get procedure?]
             [set! procedure?])]{
Bridges the updater scaffolding to the product's settings store: @racket[get]
answers a string key with a string or @racket[#f], @racket[set!] persists one.}

@defstruct*[updater-runtime
            ([config updater-config?]
             [destination-dir path-string?]
             [settings updater-settings-adapter?]
             [fetch procedure?]
             [download procedure?]
             [box box?]
             [silent-interval real?])]{
The product's update surface: config, destination, settings bridge,
injectable transport hooks, the phase box, and the silent-check interval.
Run @racket[updater-runtime-check!] and @racket[updater-runtime-download!]
on a product-owned worker thread; the RVT1 layer observes
@racket[updater-runtime-state].}

@defthing[silent-check-interval-seconds exact-positive-integer?]{
Default interval between silent update checks: four hours, in seconds.
Supplied as the @racket[#:silent-interval-seconds] default and overridable
per runtime.}

@defproc[(make-updater-runtime [#:config config updater-config?]
                               [#:destination-dir destination-dir path-string?]
                               [#:settings settings updater-settings-adapter?]
                               [#:fetch fetch procedure? fetch-update-manifest]
                               [#:download download procedure? download-update]
                               [#:silent-interval-seconds silent-interval real? silent-check-interval-seconds])
         updater-runtime?]{
Builds the scaffolding. The default transport hooks are the real
deadline-bounded updaters; tests and products with injected clients
override them.}

@defproc[(updater-runtime-state [runtime updater-runtime?]) hash?]{
The current phase snapshot: @racket['status] drawn from
@racket["idle" "checking" "available" "downloading" "downloaded" "error"],
@racket['percent], @racket['message], and @racket['downloaded_path].}

@defproc[(updater-runtime-check! [runtime updater-runtime?])
         (or/c #f update-candidate?)]{
Fetches and selects against the config, drives the download when one is
available, and writes the silent-check stamp because the check settled —
whether it answered or raised. The error propagates with the phase
recorded.}

@defproc[(updater-runtime-download! [runtime updater-runtime?]
                                    [candidate update-candidate?])
         path?]{
Downloads the candidate into the destination directory with progress
reflected in the phase box, verifies, and records the path.}

@defproc[(silent-check-due? [runtime updater-runtime?]
                            [now-seconds exact-positive-integer?]) boolean?]{
@racket[#t] when no stamp exists or the interval has elapsed since the
last settled check.}

@defproc[(mark-silent-checked! [runtime updater-runtime?]
                               [now-seconds exact-positive-integer?]) void?]{
Persists the settled-check stamp behind the settings adapter.}

@defproc[(draw-rollout-bucket) (integer-in 0 99)]{
Draws one rollout bucket from the operating-system entropy pool;
@racket[racket/base]'s PRNG has a fixed seed and must not be used for
rollout placement.}

@defproc[(resolve-rollout-bucket!
          [settings updater-settings-adapter?]
          [key (or/c string? symbol?) "update.rollout-bucket"])
         (integer-in 0 99)]{
Recovers this installation's sticky rollout bucket from the settings
adapter, drawing and persisting a fresh value on first run. A corrupt or
out-of-range stored value redraws; a store that cannot persist degrades
to an unpersisted draw. Pass the result to @racket[updater-config] as its
@racket[rollout-bucket].}

@defproc[(platform-installation? [value any/c]) boolean?]{
Recognizes an opaque first-party portable replacement transaction. Its plan,
health and commit callbacks, and target-scoped lock identity remain private so
callers cannot bypass the installation invariants.}

@subsection{Versions and Channels}

@defproc[(version? [value any/c]) boolean?]{Recognizes SemVer 2.0 version strings.}
@defproc[(version-compare [left string?] [right string?]) (or/c -1 0 1)]{
Compares SemVer precedence; build metadata does not affect the result.}
@defproc[(version<? [left string?] [right string?]) boolean?]{
Reports SemVer precedence; equivalent to a negative
@racket[version-compare] result.}
@defproc[(version<=? [left string?] [right string?]) boolean?]{SemVer @math{<=}.}
@defproc[(version=? [left string?] [right string?]) boolean?]{SemVer equality by precedence.}
@defproc[(version>=? [left string?] [right string?]) boolean?]{SemVer @math{>=}.}
@defproc[(version>? [left string?] [right string?]) boolean?]{SemVer @math{>}.}
@defproc[(valid-channel? [value any/c]) boolean?]{Recognizes @racket['stable], @racket['beta], and @racket['dev].}
@defproc[(channel-accepts-version? [channel symbol?] [version string?]) boolean?]{
Checks whether a version is allowed by a release channel.}

@subsection{Release Target Metadata}

These helpers live in the leaf module @tt{rivet/distribution/identity}
and are also re-exported by @racketmodname[rivet/distribution]. Requiring the
leaf module does not initialize cryptographic factories or platform adapters.

@defproc[(platform-symbol [os symbol? (system-type 'os)])
         (or/c 'windows 'macos 'linux)]{
Maps Racket's @racket['windows], @racket['macosx], and @racket['unix]
operating-system symbols to the exact platform vocabulary used by release
manifests. Unsupported values fail instead of being classified as Linux.}

@defproc[(architecture-symbol [machine symbol? (system-type 'arch)])
         (or/c 'x64 'arm64)]{
Maps @racket['x86_64]/@racket['amd64] and
@racket['aarch64]/@racket['arm64] to the manifest architecture vocabulary.
Unsupported architectures fail instead of being classified as x64.}

@defproc[(installer-extension [installer symbol?]) string?]{
Returns the canonical filename extension for @racket['zip], @racket['targz],
@racket['msi], @racket['msix], @racket['exe], @racket['dmg], @racket['pkg],
@racket['deb], @racket['rpm], or @racket['appimage].}

@defproc[(installer-symbol? [value any/c]) boolean?]{
Returns true when @racket[value] is any release-asset installer kind accepted by
@racket[installer-extension].}

@defproc[(feed-installer-symbol? [value any/c]) boolean?]{
Returns true when @racket[value] is a kind a signed update feed may carry:
@racket['zip], @racket['targz], @racket['msi], @racket['deb], @racket['rpm],
or @racket['appimage]. It returns false for formats Rivet does not self-update,
such as @racket['msix] and @racket['dmg].}

@defproc[(rfc3339-now [seconds real? (current-seconds)]) string?]{
Formats @racket[seconds] in UTC at second precision, using the RFC 3339 form
stored in a manifest's @racket[published-at] field.}

@subsection{Signed Manifests}

@racket[update-artifact] values describe one platform artifact using the fields
@racket[platform], @racket[architecture], @racket[url], @racket[sha256],
@racket[size], @racket[installer], and @racket[arguments].
@racket[update-manifest] values contain the signed application and release
policy plus a non-empty list of artifacts. The minimum updatable version and
optional rollback predecessor must both be older than the release version.
Artifact sizes are positive, and a manifest cannot repeat the same platform,
architecture, and installer identity. Payloads and signed wrappers contain
exactly one JSON value and reject fields outside their versioned schema, so a
publisher typo cannot be silently ignored.

@defproc[(write-signed-manifest [manifest update-manifest?]
                                [private-key any/c]
                                [key-id string?]
                                [out output-port? (current-output-port)])
         void?]{
Validates, serializes, and signs a manifest payload with Ed25519.}
@defproc[(read-signed-manifest [input input-port?])
         (values update-manifest? bytes? string? bytes?)]{
Decodes a signed wrapper for inspection and returns its parsed manifest, exact
payload bytes, key ID, and signature bytes. This procedure does not
authenticate them; update clients should use @racket[verify-signed-manifest].}
@defproc[(verify-signed-manifest [input input-port?]
                                 [public-key any/c]
                                 [#:key-id expected-key-id (or/c #f string?) #f])
         update-manifest?]{
Verifies the expected key ID and Ed25519 signature over the exact payload bytes
before parsing or exposing the manifest.}

@defthing[manifest-schema-version exact-positive-integer? #:value 1]{
The versioned schema tag carried by every manifest payload.}

@defproc[(manifest->payload-bytes [manifest update-manifest?]) bytes?]{
Serializes a manifest into the exact canonical payload bytes a signature
covers. Publishers sign these bytes; there is no second serialization.}

@defproc[(payload-bytes->manifest [payload bytes?]) update-manifest?]{
Parses canonical payload bytes into a manifest. The closed schema rejects
unknown fields, trailing JSON values, and contradictory policy, whether or
not the payload was authenticated.}

@subsection{Key and Digest Primitives}

The same primitives the updater uses, exposed for release tooling and
tests. Keys are Racket @racket[crypto] key values; readers accept the
standard DER encodings (SubjectPublicKeyInfo, OneAsymmetricKey,
PrivateKeyInfo) and Rivet's textual forms.

@defproc[(read-ed25519-public-key [path path-string?]) any/c]{
Reads and validates an Ed25519 public key from a file.}
@defproc[(read-ed25519-private-key [path path-string?]) any/c]{
Reads and validates an Ed25519 private key from a file.}
@defproc[(bytes->ed25519-public-key [raw bytes?]) any/c]{
Decodes an embedded public key from bytes, the form release builds embed
in application source.}
@defproc[(ed25519-sign [private-key any/c] [message bytes?]) bytes?]{
Signs @racket[message] with Ed25519 and returns the 64-byte signature.}
@defproc[(ed25519-verify [public-key any/c]
                         [message bytes?]
                         [signature bytes?])
         boolean?]{
Verifies an Ed25519 signature; @racket[#f] for any malformed signature.}
@defproc[(sha256-bytes [input bytes?]) bytes?]{
Returns the raw SHA-256 digest of a byte string.}
@defproc[(sha256-file [path path-string?]) bytes?]{
Returns the raw SHA-256 digest of a file's exact bytes.}
@defproc[(sha256-file/hex [path path-string?]) string?]{
Returns the lowercase hexadecimal SHA-256 digest of a file, the form signed
manifests carry.}
@defproc[(bytes->base64-string [value bytes?]) string?]{
Standard base64 encoding, used by signed wrappers and embedded keys.}
@defproc[(base64-string->bytes [value string?]) bytes?]{
Decodes standard base64, raising on malformed input.}

@subsection{Selecting and Installing an Update}

An @racket[updater-config] records the application ID, current version,
channel, platform, architecture, public key, expected key ID, deterministic
rollout bucket, and maximum download size.

@defproc[(fetch-update-manifest [manifest-url string?]
                                [public-key any/c]
                                [#:key-id key-id (or/c #f string?) #f]
                                [#:trusted-keys trusted-keys (or/c #f (listof (cons/c string? bytes?))) #f]
                                [#:maximum-bytes maximum-bytes exact-positive-integer? (* 1024 1024)]
                                [#:connect-timeout-seconds connect-timeout-seconds real? 30]
                                [#:idle-timeout-seconds idle-timeout-seconds real? 60]
                                [#:trusted-ca-file trusted-ca-file (or/c #f path-string?) #f])
         update-manifest?]{
Downloads a bounded manifest using Waybill's HTTPS transport, then verifies
Rivet's original signed payload bytes and key-rotation policy. Only HTTPS
redirects and HTTP 200 are accepted. Both timeouts must be finite positive
numbers, and their sum is the total deadline for each attempt.
The optional @racket[trusted-ca-file] scopes certificate trust to this
request while retaining hostname verification. Up to three attempts are
made for classified transient transfer failures; server retry delays
greater than two seconds are not shortened. Signature and key-ID
failures are never retried.}

@defproc[(fetch-sibling-asset [url string?]
                              [destination path-string?]
                              [#:sha256 expected-sha256 (or/c #f string?) #f]
                              [#:maximum-bytes maximum-bytes exact-positive-integer? (* 1024 1024 1024)]
                              [#:on-progress on-progress procedure? void]
                              [#:connect-timeout-seconds connect-timeout-seconds (real-in 0.001 3600) 30]
                              [#:idle-timeout-seconds idle-timeout-seconds (real-in 0.001 3600) 60]
                              [#:trusted-ca-file trusted-ca-file (or/c #f path-string?) #f])
         path?]{
Downloads a release sidecar or sibling artifact using Waybill 0.4.4 or newer.
Only HTTPS redirects and HTTP 200 are accepted; Rivet rejects HTML headers
before body progress. The byte cap and finite connection/idle deadlines
(total is their sum), framing and optional trusted SHA-256 are checked before
publication. The optional CA file scopes trust without bypassing hostname
verification. There are no implicit retries. Failure or interruption preserves
an existing destination and removes staging. Omitting a trusted digest does not
authenticate the sidecar.}
@defproc[(select-update [config updater-config?] [manifest update-manifest?]
                        [#:install-kind install-kind
                         (or/c #f 'portable 'targz 'msi 'appimage 'package-manager) #f])
         (or/c #f update-candidate?)]{
Applies identity, channel, version, minimum-version, rollout, platform,
architecture, component, and install-kind policy. @racket['portable] accepts
both the portable ZIP and the Linux tar.gz feed shape; @racket['targz] forces
the archive when a feed publishes both, and the other kinds match their own
installer.}
@defproc[(download-update [config updater-config?]
                          [candidate update-candidate?]
                          [destination path-string?]
                          [#:on-progress on-progress procedure? void]
                          [#:progress-every progress-every
                           (or/c #f exact-positive-integer?) #f]
                          [#:stall-timeout-seconds stall-timeout-seconds (real-in 0.001 3600) 60]
                          [#:total-timeout-seconds total-timeout-seconds (or/c #f real?) #f]
                          [#:connect-timeout-seconds connect-timeout-seconds (or/c #f real?) 30]
                          [#:trusted-ca-file trusted-ca-file (or/c #f path-string?) #f])
         path?]{
Delegates the authenticated artifact's HTTPS transfer, response framing,
size, SHA-256 and atomic publication to Waybill 0.4.3 or newer.
Only HTTPS hops and HTTP 200 are accepted. A declared Content-Length must
match the signed size. Timeouts must be finite and positive when enabled.
The total deadline includes connection and body transfer; the connection
bound defaults to 30 seconds per hop, and @racket[trusted-ca-file] scopes
certificate trust without disabling hostname verification.
@racket[on-progress] receives cumulative downloaded bytes, starting at zero
and ending at the downloaded size. Intermediate reports are throttled to about
one per percent of the signed artifact size. The callback runs on the
Waybill-owned network worker, not the caller, and should quickly dispatch
or record UI work. HTTP 200 error bodies fail the signed size/digest checks
rather than a Content-Type heuristic. Breaking the caller cleans up the
worker and its staging; the previous destination survives precommit failure. A
final byte count reports transfer progress, not successful verification.
Pass @racket[progress-every] to select a byte cadence; @racket[#f] uses the
one-percent default. Small cadences are appropriate for an activity watchdog,
not direct UI rendering.}

@defproc[(verify-update-artifact! [candidate update-candidate?] [path path-string?])
         path-string?]{
Checks the downloaded file's byte size and SHA-256 digest against the signed
manifest and returns @racket[path]. Used by custom install flows;
@racket[download-update] already applies it before moving a verified
artifact into place.}

@defproc[(make-install-plan [candidate update-candidate?]
                            [downloaded-path path-string?]
                            [#:backup-path backup-path (or/c #f path-string?) #f]
                            [#:install install procedure?]
                            [#:restart restart procedure? void]
                            [#:rollback rollback procedure? void])
         install-plan?]{
Builds the plan consumed by @racket[execute-install-plan!] for
product-specific native installers. Rivet's portable adapter constructs its
own plan through @racket[prepare-platform-installation].}

@subsection{Managed Check and Download Lifecycle}

@defproc[(current-update-architecture) (or/c 'x64 'arm64)]{
Returns the architecture symbol used by Rivet release manifests.}

@defproc[(make-updater
          [#:application-id application-id string?]
          [#:current-version current-version string?]
          [#:channel channel (or/c 'stable 'beta 'dev) 'stable]
          [#:platform platform
           (or/c 'windows 'macos 'linux) (current-update-platform)]
          [#:architecture architecture
           (or/c 'x64 'arm64) (current-update-architecture)]
          [#:install-kind install-kind
           (or/c #f 'portable 'targz 'msi 'appimage 'package-manager) #f]
          [#:component component (or/c #f 'app 'cli 'tool) #f]
          [#:public-key public-key any/c]
          [#:key-id key-id string?]
          [#:trusted-keys trusted-keys (listof (cons/c string? bytes?)) '()]
          [#:manifest-url manifest-url string?]
          [#:data-directory data-directory path-string?]
          [#:destination destination (or/c #f (-> update-candidate? path-string?)) #f]
          [#:after-download after-download
           (or/c #f (-> path? update-candidate? path?)) #f]
          [#:rollout-bucket rollout-bucket (integer-in 0 99)]
          [#:maximum-manifest-bytes maximum-manifest-bytes
           exact-positive-integer? (* 1024 1024)]
          [#:maximum-download-bytes maximum-download-bytes
           exact-positive-integer? (* 512 1024 1024)]
          [#:check-timeout check-timeout (and/c real? positive?) 30.0]
          [#:stall-timeout stall-timeout (and/c real? positive?) 120.0]
          [#:total-timeout total-timeout
           (and/c real? positive?) (* 30.0 60.0)])
         updater?]{
Creates an opaque updater that centralizes signed-manifest checking, candidate
selection, bounded background download, progress, cancellation, and terminal
state. @racket[public-key] may be a parsed Ed25519 key or DER bytes, which are
decoded lazily during the first check. @racket[rollout-bucket] must be a stable
per-installation value from 0 through 99; do not choose a new random value on
each check. @racket[component] selects a component-tagged artifact
(@racket['app], @racket['cli], or @racket['tool]); the default @racket[#f]
selects the component-less artifact. @racket[destination] maps the selected
candidate to the product's staging path; when it is @racket[#f], the default
name under @racket[data-directory] is used. @racket[after-download] runs once
the artifact is verified and before the updater publishes the terminal
@racket["downloaded"] phase; it receives the verified path and the selected
candidate, and returns the path to publish — products that replace a running
image in place (an AppImage swap) use this to install the artifact and report
the replaced image's path. Unsupported platforms and
architectures fail at construction instead of silently selecting the wrong
artifact. Installation and restart remain owned by the native host or
platform adapter.}

On Windows, pass @racket['msi] for an MSI-installed copy; release manifests
carry a signed MSI entry alongside the portable ZIP, and the linked host
library's @tt{rivet::update::MsiHandoff} owns the bounded
quit/install/relaunch step. Linux AppImage copies pass @racket['appimage] and
use the platform adapter for the atomic replacement.

@defproc[(updater? [value any/c]) boolean?]{
Recognizes an updater created by @racket[make-updater].}

@defproc[(updater-check! [instance updater?]) hash?]{
Synchronously fetches and authenticates the manifest under
@racket[check-timeout], selects the matching candidate, and returns a JSON-safe
immutable result whose @racket['status] is @racket["available"],
@racket["up-to-date"], or @racket["error"]. An available result also carries
the artifact @racket['url], size, installer symbol, build, and published
time for product CLIs and automation.}

@defproc[(updater-download! [instance updater?]) void?]{
Starts the selected download on one background worker. A second check or
download is rejected while an operation is active. Byte activity is monitored
independently from UI percentage changes; exceeding the no-progress or total
deadline interrupts the worker, removes its partial file, and publishes an
error state.}

@defproc[(updater-cancel! [instance updater?]) boolean?]{
Requests cancellation of an active download. Returns @racket[#t] when a worker
was interrupted and @racket[#f] when no download was active.}

@defproc[(updater-candidate [instance updater?]) (or/c update-candidate? #f)]{
Returns the authenticated candidate the last successful check selected, or
@racket[#f] before any check selects one. The candidate survives a failed or
cancelled download so a product can report the offered artifact and retry;
a new check clears it first. Products that own the native install handoff use
it for the artifact SHA-256, installer kind, and rollback policy.}

@defproc[(updater-state [instance updater?]) hash?]{
Returns an immutable, synchronized, JSON-safe snapshot with phase, percent,
message, downloaded path, available version, and current version fields.
Contained strings and JSON collections are immutable as well as the top-level
hash. The stable phase vocabulary is @racket["idle"], @racket["checking"],
@racket["available"], @racket["up-to-date"], @racket["downloading"],
@racket["downloaded"], @racket["cancelled"], and @racket["error"]. A failed
or cancelled download retains its authenticated candidate so an application
may explicitly retry; starting a new check resets it.}

@defproc[(updater-wait [instance updater?]
                       [timeout (or/c #f (and/c real? (not/c negative?))) #f])
         (or/c #f hash?)]{
Waits for the active download and returns its terminal snapshot. Returns
@racket[#f] when a finite timeout expires.}

@defproc[(execute-install-plan! [plan install-plan?]
                                [#:health-check health-check (-> any/c) (lambda () #t)]
                                [#:commit commit (-> any/c) void]
                                [#:journal-path journal-path (or/c #f path-string?) #f])
         any/c]{
Runs the native installation and restart callbacks, then requires
@racket[health-check] to return a true value before committing. The return
value is the restart callback's result, preserving the original procedure
contract. If any step fails and the signed policy allows rollback, the rollback
callback runs before the exception is re-raised.

When @racket[journal-path] is provided, every destructive phase is written to
an atomically replaced JSON journal. The restart callback must start the
replacement and return so the health check and commit can complete. Use an
absolute downloaded path and make rollback idempotent when durable recovery is
enabled.}

@defproc[(recover-install-plan! [plan install-plan?]
                                [journal-path path-string?]
                                [#:commit commit (-> any/c) void])
         (or/c 'committed 'rolled-back)]{
Recovers an interrupted journal for the exact same signed candidate, download,
and backup paths. A transaction already marked healthy commits; any other
unfinished phase rolls back when the signed manifest permits it. A mismatched
plan, malformed journal, forbidden rollback, or failed rollback is rejected
without deleting the evidence needed for diagnosis or another recovery
attempt.}

@subsection{First-Party Platform Replacement}

@defproc[(current-update-platform) (or/c 'windows 'macos 'linux)]{
Returns the update-platform symbol for the running operating system.}

@defproc[(current-install-kind [executable (or/c #f path-string?)
                                              (find-system-path 'run-file)])
         (or/c 'portable 'appimage 'package-manager)]{
Classifies the running installation for artifact selection: AppImage builds
detect their @envvar{APPIMAGE} environment, deb and rpm installations
resolve under @filepath{/opt} or @filepath{/usr}, and everything else is
portable. On Windows and macOS this always reports @racket['portable].
Pass @racket[#:install-kind] from this procedure to
@racket[select-update] or @racket[make-updater] so a machine never selects
a payload its installation cannot own. @racket['portable] accepts both the
portable ZIP and the Linux tar.gz shape, so a tar.gz-only feed remains
reachable; pass @racket['targz] explicitly to force the archive when a feed
publishes both shapes.}

@defproc[(platform-installer-policy [platform symbol?]
                                    [installer symbol?])
         (or/c 'portable 'package-manager 'unsupported)]{
Classifies the signed artifact. Portable ZIPs, Linux tar.gz trees, and Linux
AppImages may use Rivet's atomic replacement adapter. MSI, MSIX, DMG, PKG,
deb, and rpm remain owned by the native installer or package manager, so the
portable adapter will not silently bypass elevation, receipts, or repository
policy.}

@defproc[(verify-platform-payload! [platform symbol?]
                                   [payload path-string?])
         void?]{
Applies the platform trust gate to a staged portable payload: Authenticode on
Windows, deep strict code-signature verification on macOS, and the already
verified signed-manifest size/SHA-256 boundary on Linux.}

@defproc[(prepare-platform-installation
          [candidate update-candidate?]
          [downloaded-path path-string?]
          [#:target target-path complete-path?]
          [#:restart restart procedure?]
          [#:health-check health-check procedure?]
          [#:verify-staged verify-staged (or/c #f procedure?) #f]
          [#:backup-path backup-path (or/c #f complete-path?) #f])
         platform-installation?]{
Builds a same-filesystem, atomic portable replacement. The verified archive
is staged and platform-verified before the old target moves. A durable marker
distinguishes first installation from replacement, so rollback is safe in
every interruption window. Target, download, and backup paths must be absolute
and distinct. The verifier override is intended for development artifacts and
tests; production callers should use the default fail-closed verifier.}

@defproc[(execute-platform-installation!
          [installation platform-installation?]
          [#:journal-path journal-path (or/c #f path-string?) #f])
         any/c]{
Executes the prepared replacement with its restart, health, rollback, and
commit callbacks. A backup is deleted only after health succeeds. Only one
thread or process may execute or recover an installation at a time; a
competing transaction fails before touching shared filesystem state.}

@defproc[(recover-platform-installation!
          [installation platform-installation?]
          [journal-path path-string?])
         (or/c 'committed 'rolled-back)]{
Recovers the exact prepared replacement. Interrupted commits are repeated;
earlier phases restore the previous payload when signed policy permits it. The
same installation-scoped lock used by execution protects recovery.}

@section{Command-Line Workflow}

The command inventory below mirrors @filepath{rivet-cli/usage.rkt}, which is
the single source of truth for every flag and variant; run @tt{raco rivet
help} for the full annotated table.

@verbatim{
raco rivet new <name> [--without-updates]   create a native starter project with release kit
raco rivet doctor [--json] [--release]   inspect the native toolchain; the
                                         --release form runs the release gate
raco rivet entitlements --json|--plist|--check APP
                                         emit or enforce macOS entitlements
raco rivet inspect [--json]              show the project edit/verification map
raco rivet acceptance [--json] [--dry-run] [--suite <id>]
                                         run declared acceptance suites
raco rivet matrix <report.json>...       aggregate per-platform acceptance reports
raco rivet verify-remote --repo O/R --ref REF
                                         trigger and fold remote acceptance legs
raco rivet schema --json|--output <file>|check <file>
                                         emit, baseline, or reject API changes
raco rivet clean                         remove generated .rivet/build/dist output
raco rivet support-bundle                collect a redacted doctor/inspect/log bundle
raco rivet build                         compile backend and native host
raco rivet generate [--check]            regenerate Swift, C++, and Kotlin clients
raco rivet dev                           build and run the current application
raco rivet package [--production]        create and verify a distributable
raco rivet release [--development] [--without-updates] [--update-payload ...]
                                         build installer, signed update manifest, SBOM
raco rivet manifest-compose <inputs...>  compose update manifests
raco rivet sign-manifest ...             compose and sign a family update manifest
raco rivet update-keys --key-id <id>     generate the Ed25519 update keypair
raco rivet check-release-version [tag]   check VERSION, rivet.rktd, carriers, and tag
raco rivet verify-release-assets ...     verify signed release asset parity
raco rivet i18n                          verify shared/i18n parity, regenerate tables
raco rivet measure size|startup          report artifact size/launch against budgets
raco rivet compliance                    generate SBOM/notices and run the license audit
raco rivet apple-review --channel ...    inspect an actual Apple artifact
raco rivet verify [--production]         re-verify the current packaged artifact
raco rivet help; raco rivet --version    help text; installed release version
}

Production application releases require publisher-controlled platform signing
credentials and a separate Ed25519 update-signing key. Secrets must be supplied
through the documented release environment and must not be committed to an
application or to Rivet.

@section{Further Reading}

The source repository contains the full getting-started guides, architecture,
RVT1 protocol specification, runtime limits, production signing guide, system
services guide, and release/update threat model. See
@url{https://github.com/turlamai-labs/rivet} and the bilingual homepage at
@url{https://rivet.jrtx.site/}; the transport-neutral schema contract lives in
@url{https://github.com/turlamai-labs/keel}.
