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
%%% window.location.replace().  HTTP 200 (rather than 303) is required so that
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
%%
%% GET  – returns HTTP 200 with FAIR Signposting Link header and an
%%         HTML body that redirects the browser to the GUI share page.
%% HEAD – returns HTTP 200 with the same headers, no body.
%% @end
%%--------------------------------------------------------------------
-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    ?info("[page_public_share] GET ~s | headers: ~p",
          [ShareId, maps:to_list(cowboy_req:headers(Req))]),
    try
        {LinkHeaders, GuiUrl, LinksetUrl, JsonLd} = build_response_info(ShareId, Req),
        HtmlBody = share_landing_page:build(GuiUrl, LinksetUrl, JsonLd),
        Headers  = maps:put(?HDR_CONTENT_TYPE, <<"text/html; charset=utf-8">>, LinkHeaders),
        cowboy_req:reply(?HTTP_200_OK, Headers, HtmlBody, Req)
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving public share landing page",
                         Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_400_BAD_REQUEST, Req)
    end;


% STARY KOD:
% handle(<<"GET">>, Req) ->
%     ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
%     Uri = oz_worker:get_uri(gui_static:oz_worker_gui_path(?PUBLIC_SHARE_GUI_PATH(ShareId))),
%     cowboy_req:reply(?HTTP_303_SEE_OTHER, #{?HDR_LOCATION => Uri}, Req)


handle(<<"HEAD">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    ?info("[page_public_share] HEAD ~s | headers: ~p",
          [ShareId, maps:to_list(cowboy_req:headers(Req))]),
    try
        {LinkHeaders, _GuiUrl, _LinksetUrl, _JsonLd} = build_response_info(ShareId, Req),
        Headers = maps:put(?HDR_CONTENT_TYPE, <<"text/html; charset=utf-8">>, LinkHeaders),
        cowboy_req:reply(?HTTP_200_OK, Headers, Req)
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving public share HEAD request",
                         Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_400_BAD_REQUEST, Req)
    end.

%%%===================================================================
%%% Internal functions
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds Link headers, GUI redirect URL and JSON-LD for the share.
%% Falls back to empty headers and bare GUI URL when share is not found.
%% @end
%%--------------------------------------------------------------------
-spec build_response_info(od_share:id(), cowboy_req:req()) ->
    {LinkHeaders :: #{binary() => binary()},
     GuiUrl :: binary(),
     LinksetUrl :: binary(),
     JsonLd :: binary() | undefined}.
build_response_info(ShareId, Req) ->
    LinkHeaders = share_signposting_api:build_landing_link_header(ShareId, Req),
    LinksetUrl  = share_signposting_api:build_linkset_url(ShareId, Req),
    case share_logic:get_public_data(?ROOT, ShareId) of
        {ok, ShareData} ->
            MetadataFormat = get_metadata_format(ShareData),
            GuiUrl         = build_gui_url(ShareId, MetadataFormat),
            JsonLd         = page_share_jsonld:build_manifest_jsonld(ShareId, ShareData, Req),
            {LinkHeaders, GuiUrl, LinksetUrl, JsonLd};
        {error, _} ->
            {#{}, build_gui_url(ShareId, undefined), LinksetUrl, undefined}
    end.
%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds the absolute GUI URL, appending ?metadata=<fmt> when the share
%% has a typed handle.
%% @end
%%--------------------------------------------------------------------
-spec build_gui_url(od_share:id(), binary() | undefined) -> binary().
build_gui_url(ShareId, undefined) ->
    oz_worker:get_uri(gui_static:oz_worker_gui_path(?PUBLIC_SHARE_GUI_PATH(ShareId)));
build_gui_url(ShareId, MetadataFormat) ->
    Base    = ?PUBLIC_SHARE_GUI_PATH(ShareId),
    GuiPath = <<Base/binary, "?metadata=", MetadataFormat/binary>>,
    oz_worker:get_uri(gui_static:oz_worker_gui_path(GuiPath)).

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Returns the URL-friendly metadata format for the share's handle schema,
%% or undefined when there is no handle.
%% @end
%%--------------------------------------------------------------------
-spec get_metadata_format(map()) -> binary() | undefined.
get_metadata_format(ShareData) ->
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            undefined;
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    case maps:get(<<"metadataSchema">>, HandleData, undefined) of
                        undefined -> undefined;
                        Schema    -> share_signposting_api:metadata_format_to_path(Schema)
                    end;
                _ ->
                    undefined
            end
    end.
