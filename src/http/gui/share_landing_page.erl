%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Builds the HTTP 200 landing-page HTML body for a public share.
%%%
%%% Reads the deployed OZ-Worker GUI index.html from disk, splits on
%%% </head>, and injects signposting + redirect tags there, so the
%%% browser receives the real GUI shell and is immediately redirected
%%% to the correct share view via JS.
%%% @end
%%%-------------------------------------------------------------------
-module(share_landing_page).
-author("Adam Bista").

-include_lib("ctool/include/logging.hrl").

-export([build/3]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the HTML landing page. GuiUrl is the JS redirect target.
%% LinksetUrl is the absolute URL of the linkset document injected as
%% <link rel="linkset"> in <head>.
%% When JsonLd is undefined the JSON-LD script block is omitted.
%% @end
%%--------------------------------------------------------------------
-spec build(
    GuiUrl     :: binary(),
    JsonLd     :: binary() | undefined,
    LinksetUrl :: binary()
) -> iodata().
build(GuiUrl, JsonLd, LinksetUrl) ->
    GuiStaticRoot = list_to_binary(oz_worker:get_env(gui_static_root)),
    GuiRelPath = gui_static:oz_worker_gui_path(<<"/index.html">>),
    ?debug("share_landing_page: building landing page for GUI URL ~p, JSON-LD ~p",
           [GuiUrl, JsonLd]),
    case file:read_file(<<GuiStaticRoot/binary, GuiRelPath/binary>>) of
        {ok, IndexHtml} ->
            inject_into_head(IndexHtml, GuiUrl, JsonLd, LinksetUrl);
        {error, Reason} ->
            error({cannot_read_index_html, Reason})
    end.

%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
-spec inject_into_head(
    binary(), binary(), binary() | undefined, binary()
) -> iodata().
inject_into_head(IndexHtml, GuiUrl, JsonLd, LinksetUrl) ->
    case binary:split(IndexHtml, <<"</head>">>) of
        [BeforeEndHead, AfterEndHead] ->
            [
                BeforeEndHead,
                <<"  <link rel=\"linkset\" href=\"">>, html_escape(LinksetUrl),
                <<"\" type=\"application/linkset+json\">\n">>,
                <<"  <meta http-equiv=\"refresh\" content=\"0; url=\"">>,
                html_escape(GuiUrl), <<"\">">>,

                jsonld_script_tag(JsonLd),
                <<"  <script>\n">>,
                <<"    window.addEventListener(\"DOMContentLoaded\", function() {\n">>,
                <<"      window.location.replace(\"">>, js_escape(GuiUrl), <<"\");\n">>,
                <<"    });\n">>,
                <<"  </script>\n">>,
                <<"</head>">>,
                AfterEndHead
            ];
        _ ->
            error(head_tag_not_found_in_index_html)
    end.

%% @private
%% Renders the Schema.org JSON-LD <script> block; omitted when undefined.
-spec jsonld_script_tag(binary() | undefined) -> iodata().
jsonld_script_tag(undefined) ->
    [];
jsonld_script_tag(JsonLd) ->
    [
        <<"  <script type=\"application/ld+json\">\n">>,
        safe_for_script(JsonLd),
        <<"\n  </script>\n">>
    ].

%% @private
%% Escapes "</" -> "<\/" in JSON embedded in <script> to prevent early close.
-spec safe_for_script(binary()) -> binary().
safe_for_script(Json) ->
    binary:replace(Json, <<"</">>, <<"<\\/">>, [global]).

%% @private
%% Escapes & and " for values placed in HTML attributes.
-spec html_escape(binary()) -> binary().
html_escape(Bin) ->
    Bin1 = binary:replace(Bin, <<"&">>, <<"&amp;">>, [global]),
    binary:replace(Bin1, <<"\"">>, <<"&quot;">>, [global]).

%% @private
%% Escapes \ and " for values placed inside JS string literals.
-spec js_escape(binary()) -> binary().
js_escape(Bin) ->
    Bin1 = binary:replace(Bin, <<"\\">>, <<"\\\\">>, [global]),
    binary:replace(Bin1, <<"\"">>, <<"\\\"">>, [global]).
