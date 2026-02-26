%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Generates the HTML landing page served for public shares.
%%%
%%% The page:
%%%   1. Declares the linkset resource via <link rel="linkset"> in <head>
%%%      so that crawlers and signposting clients can discover it without
%%%      executing JavaScript.
%%%   2. Embeds the Schema.org JSON-LD block for search engine indexing
%%%      and machine-readable metadata discoverability (view-source friendly).
%%%   3. Immediately redirects the browser to the GUI share page via
%%%      window.location.replace() (no history entry, same UX as 303).
%%%   4. Falls back to <meta http-equiv="refresh"> for browsers without JS.
%%%
%%% The full linkset is served by the dedicated /share/:id/linkset endpoint.
%%%
%%% Rationale for HTTP 200 + JS redirect (instead of HTTP 303):
%%%   FAIR assessment tools (e.g. F-UJI) require HTTP 200 on the canonical
%%%   landing page URL.  A 303 redirect would move the signposting Link header
%%%   to the redirect target, breaking the signposting chain required by the
%%%   FAIR Signposting spec and RFC 9264 (Linkset).
%%% @end
%%%-------------------------------------------------------------------
-module(share_landing_page).
-author("Adam Bista").

-export([build/3]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the HTML landing page document.
%%
%% Parameters:
%%   GuiUrl     – absolute URL of the GUI share page (JS redirect target)
%%   LinksetUrl – absolute URL of the linkset document endpoint,
%%                or undefined when share data is not available
%%   JsonLd     – Schema.org application/ld+json content to embed,
%%                or undefined when share data is not available
%%
%% When LinksetUrl / JsonLd are undefined the page still performs the
%% JS redirect but omits the machine-readable blocks.
%% @end
%%--------------------------------------------------------------------
-spec build(
    GuiUrl     :: binary(),
    LinksetUrl :: binary() | undefined,
    JsonLd     :: binary() | undefined
) -> iodata().
build(GuiUrl, LinksetUrl, JsonLd) ->
    SafeUrl = html_escape(GuiUrl),
    [
        <<"<!DOCTYPE html>\n">>,
        <<"<html lang=\"en\">\n">>,
        <<"<head>\n">>,
        <<"  <meta charset=\"UTF-8\">\n">>,
        linkset_link_tag(LinksetUrl),
        <<"  <meta http-equiv=\"refresh\" content=\"0; url=">>, SafeUrl, <<"\">\n">>,
        <<"  <title>Redirecting to share...</title>\n">>,
        <<"</head>\n">>,
        <<"<body>\n">>,
        jsonld_script(JsonLd),
        <<"  <script>\n">>,
        <<"    window.location.replace(\"">>, SafeUrl, <<"\");\n">>,
        <<"  </script>\n">>,
        <<"  <noscript>\n">>,
        <<"    <p>Redirecting to <a href=\"">>, SafeUrl, <<"\">share page</a>.</p>\n">>,
        <<"  </noscript>\n">>,
        <<"</body>\n">>,
        <<"</html>\n">>
    ].

%%%===================================================================
%%% Internal helpers
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Renders the <link rel="linkset"> element in the page <head>.
%% Omitted when LinksetUrl is undefined.
%% @end
%%--------------------------------------------------------------------
-spec linkset_link_tag(binary() | undefined) -> iodata().
linkset_link_tag(undefined) ->
    [];
linkset_link_tag(LinksetUrl) ->
    SafeUrl = html_escape(LinksetUrl),
    [<<"  <link rel=\"linkset\" href=\"">>, SafeUrl,
     <<"\" type=\"application/linkset+json\">\n">>].

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Renders the Schema.org JSON-LD <script> block.
%% Omitted when JsonLd is undefined.
%% @end
%%--------------------------------------------------------------------
-spec jsonld_script(binary() | undefined) -> iodata().
jsonld_script(undefined) ->
    [];
jsonld_script(JsonLd) ->
    [
        <<"  <script type=\"application/ld+json\">\n">>,
        safe_for_script(JsonLd),
        <<"\n  </script>\n">>
    ].

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Escapes a JSON binary for safe embedding inside an HTML <script> block.
%%
%% The only dangerous sequence in JSON-inside-HTML is "</" which, when
%% followed by "script", would prematurely close the surrounding <script>
%% tag.  Replacing "</" with "<\/" is valid in JSON (the "/" character
%% MAY be escaped per RFC 8259 §7) and neutralises the injection vector.
%% @end
%%--------------------------------------------------------------------
-spec safe_for_script(binary()) -> binary().
safe_for_script(Json) ->
    binary:replace(Json, <<"</">>, <<"<\\/">>, [global]).

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Minimal HTML escaping for URL values placed in HTML attribute values
%% and JavaScript string literals.
%%
%% Only & and " are escaped:
%%   - & is unsafe in HTML attribute values (e.g. meta refresh, href)
%%   - " would break the surrounding JS string / HTML attribute
%% @end
%%--------------------------------------------------------------------
-spec html_escape(binary()) -> binary().
html_escape(Bin) ->
    Bin1 = binary:replace(Bin, <<"&">>,  <<"&amp;">>,  [global]),
    binary:replace(Bin1,      <<"\"">>, <<"&quot;">>, [global]).
