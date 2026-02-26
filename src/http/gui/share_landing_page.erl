%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Generates the HTML landing page for public shares (HTTP 200 + JS redirect).
%%%
%%% Embeds a <link rel="linkset"> in <head>, Schema.org JSON-LD in <body>,
%%% a JS window.location.replace() redirect, and a <meta http-equiv="refresh">
%%% fallback for browsers without JS.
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
%% Builds the HTML landing page. GuiUrl is the JS redirect target.
%% When LinksetUrl or JsonLd are undefined those blocks are omitted.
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
%% Escapes "</" to "<\/" in JSON to prevent premature </script> tag closure.
%% @end
%%--------------------------------------------------------------------
-spec safe_for_script(binary()) -> binary().
safe_for_script(Json) ->
    binary:replace(Json, <<"</">>, <<"<\\/">>, [global]).

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Escapes & and " in URL values used in HTML attributes and JS literals.
%% @end
%%--------------------------------------------------------------------
-spec html_escape(binary()) -> binary().
html_escape(Bin) ->
    Bin1 = binary:replace(Bin, <<"&">>,  <<"&amp;">>,  [global]),
    binary:replace(Bin1,      <<"\"">>, <<"&quot;">>, [global]).
