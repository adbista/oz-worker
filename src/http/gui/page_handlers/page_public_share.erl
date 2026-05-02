%%%-------------------------------------------------------------------
%%% @author Lukasz Opiola
%%% @copyright (C) 2018 ACK CYFRONET AGH
%%% This software is released under the MIT license 
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Dynamic page handler for /share/:share_id.
%%%
%%% Returns HTTP 200 with a Link: rel="linkset" header and an HTML body that
%%% immediately redirects the browser to the GUI share page via
%%% window.location.replace(). HTTP 200 is required so that
%%% FAIR assessment tools can read signposting headers on the canonical URL.
%%% @end
%%%-------------------------------------------------------------------
-module(page_public_share).
-author("Lukasz Opiola").

-behaviour(dynamic_page_behaviour).

-include("http/gui_paths.hrl").
-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/http/codes.hrl").
-include_lib("ctool/include/http/headers.hrl").
-include_lib("ctool/include/logging.hrl").

-export([handle/2]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% {@link dynamic_page_behaviour} callback handle/2.
%% Returns HTTP 200 with a Link header and an HTML body that
%% redirects the browser to the GUI share page.
%% @end
%%--------------------------------------------------------------------
-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"HEAD">>, Req) -> handle(<<"GET">>, Req);
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        {GuiUrl, JsonLd, LinksetUrl} = build_response_info(ShareId),
        spawn(fun() ->
            od_share:increment_visit_count(ShareId)
        end),
        case client_prefers_jsonld(Req) of
            true ->
                serve_jsonld(ShareId, JsonLd, LinksetUrl, Req);
            false ->
                serve_landing_page(GuiUrl, JsonLd, LinksetUrl, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving public share landing page",
                         Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_400_BAD_REQUEST, Req)
    end.


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Checks whether the client explicitly prefers application/ld+json
%% in the Accept header which request the canonical share URL with
%% Accept: application/ld+json and expect a raw JSON-LD body).
%% @end
%%--------------------------------------------------------------------
-spec client_prefers_jsonld(cowboy_req:req()) -> boolean().
client_prefers_jsonld(Req) ->
    try
        Accepted = cowboy_req:parse_header(<<"accept">>, Req, []),
        lists:any(fun
            ({{<<"application">>, <<"ld+json">>, _Params}, _Quality, _AcceptExt}) -> true;
            (_) -> false
        end, Accepted)
    catch _:_ ->
        false
    end.


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Serves the raw JSON-LD document with Content-Type: application/ld+json
%% and the signposting Link header. Falls back to HTTP 404 when no
%% JSON-LD is available for the share.
%% @end
%%--------------------------------------------------------------------
-spec serve_jsonld(od_share:id(), binary() | undefined, binary(), cowboy_req:req()) ->
    cowboy_req:req().
serve_jsonld(_ShareId, undefined, _LinksetUrl, Req) ->
    cowboy_req:reply(?HTTP_404_NOT_FOUND, Req);
serve_jsonld(_ShareId, JsonLd, LinksetUrl, Req) ->
    LinkHeader = <<"<", LinksetUrl/binary, ">; rel=\"linkset\"; type=\"application/linkset+json\"">>,
    Headers = #{
        ?HDR_CONTENT_TYPE => <<"application/ld+json">>,
        <<"link">> => LinkHeader
    },
    cowboy_req:reply(?HTTP_200_OK, Headers, JsonLd, Req).


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Serves the HTML landing page that redirects the browser to the GUI
%% share page (default behaviour for browsers).
%% @end
%%--------------------------------------------------------------------
-spec serve_landing_page(binary(), binary() | undefined, binary(), cowboy_req:req()) ->
    cowboy_req:req().
serve_landing_page(GuiUrl, JsonLd, LinksetUrl, Req) ->
    HtmlBody = share_landing_page:build(GuiUrl, JsonLd, LinksetUrl),
    LinkHeader = <<"<", LinksetUrl/binary, ">; rel=\"linkset\"; type=\"application/linkset+json\"">>,
    Headers = #{
        ?HDR_CONTENT_TYPE => <<"text/html; charset=utf-8">>,
        <<"link">> => LinkHeader
    },
    cowboy_req:reply(?HTTP_200_OK, Headers, HtmlBody, Req).


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds Link headers, GUI redirect URL and JSON-LD for the share.
%% Falls back to empty headers and bare GUI URL when share is not found.
%% @end
%%--------------------------------------------------------------------
-spec build_response_info(od_share:id()) ->
    {GuiUrl     :: binary(),
     JsonLd     :: binary() | undefined,
     LinksetUrl :: binary()}.
build_response_info(ShareId) ->
    LinksetUrl = handle_signposting:build_linkset_redirect_url(ShareId),
    GuiUrl     = build_gui_url(ShareId),
    case share_logic:get_public_data(?ROOT, ShareId) of
        {ok, ShareData} ->
            HandleId = maps:get(<<"handleId">>, ShareData),
            JsonLd = try
                handle_metadata_cache:get_or_generate(HandleId)
            catch Class2:Reason2:Stacktrace2 ->
                ?debug_exception("Failed to build web discovery JSON-LD for share",
                                 Class2, Reason2, Stacktrace2),
                undefined
            end,
            {GuiUrl, JsonLd, LinksetUrl};
        {error, _} ->
            {GuiUrl, undefined, LinksetUrl}
    end.
%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds the absolute GUI URL for the share.
%% @end
%%--------------------------------------------------------------------
-spec build_gui_url(od_share:id()) -> binary().
build_gui_url(ShareId) ->
    oz_worker:get_uri(gui_static:oz_worker_gui_path(?PUBLIC_SHARE_GUI_PATH(ShareId))).

