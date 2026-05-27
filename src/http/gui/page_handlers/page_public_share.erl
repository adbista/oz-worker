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

-record(share_resources, {
    gui_url :: binary(),
    json_ld :: binary() | undefined,
    linkset_url :: binary()
}).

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
        ShareResources = resolve_share_resources(ShareId),
        spawn(fun() ->
            od_share:increment_visit_count(ShareId)
        end),
        case client_prefers_jsonld(Req) of
            true ->
                serve_jsonld(ShareResources, Req);
            false ->
                serve_landing_page(ShareResources, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception(
            ?autoformat_with_msg("Error while serving public share page", [ShareId]),
            Class, Reason, Stacktrace
        ),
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
-spec serve_jsonld(#share_resources{}, cowboy_req:req()) ->
    cowboy_req:req().
serve_jsonld(#share_resources{json_ld = undefined}, Req) ->
    cowboy_req:reply(?HTTP_404_NOT_FOUND, Req);
serve_jsonld(#share_resources{json_ld = JsonLd, linkset_url = LinksetUrl}, Req) ->
    Headers = #{
        ?HDR_CONTENT_TYPE => <<"application/ld+json">>,
        <<"link">> => build_link_header(LinksetUrl)
    },
    cowboy_req:reply(?HTTP_200_OK, Headers, JsonLd, Req).


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Serves the HTML landing page that redirects the browser to the GUI
%% share page (default behaviour for browsers).
%% @end
%%--------------------------------------------------------------------
-spec serve_landing_page(#share_resources{}, cowboy_req:req()) ->
    cowboy_req:req().
serve_landing_page(#share_resources{
    gui_url = GuiUrl,
    json_ld = JsonLd,
    linkset_url = LinksetUrl
}, Req) ->
    HtmlBody = share_landing_page:build(GuiUrl, JsonLd, LinksetUrl),
    Headers = #{
        ?HDR_CONTENT_TYPE => <<"text/html; charset=utf-8">>,
        <<"link">> => build_link_header(LinksetUrl)
    },
    cowboy_req:reply(?HTTP_200_OK, Headers, HtmlBody, Req).


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Resolves URLs and generated JSON-LD used to serve the public share.
%% Falls back to bare GUI URL without JSON-LD when share is not found.
%% @end
%%--------------------------------------------------------------------
-spec resolve_share_resources(od_share:id()) -> #share_resources{}.
resolve_share_resources(ShareId) ->
    LinksetUrl = handle_signposting:build_linkset_redirect_url(ShareId),
    GuiUrl     = build_gui_url(ShareId),
    JsonLd = case share_logic:get_public_data(?ROOT, ShareId) of
        {ok, ShareData} ->
            HandleId = maps:get(<<"handleId">>, ShareData),
            try
                handle_metadata_cache:get_or_generate(HandleId)
            catch Class:Reason:Stacktrace ->
                ?debug_exception("Failed to build web discovery JSON-LD for share",
                                 Class, Reason, Stacktrace),
                undefined
            end;
        {error, _} ->
            undefined
    end,
    #share_resources{
        gui_url = GuiUrl,
        json_ld = JsonLd,
        linkset_url = LinksetUrl
    }.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds the signposting Link header value for the share.
%% @end
%%--------------------------------------------------------------------
-spec build_link_header(binary()) -> binary().
build_link_header(LinksetUrl) ->
    <<"<", LinksetUrl/binary, ">; rel=\"linkset\"; type=\"application/linkset+json\"">>.


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds the absolute GUI URL for the share.
%% @end
%%--------------------------------------------------------------------
-spec build_gui_url(od_share:id()) -> binary().
build_gui_url(ShareId) ->
    oz_worker:get_uri(gui_static:oz_worker_gui_path(?PUBLIC_SHARE_GUI_PATH(ShareId))).
