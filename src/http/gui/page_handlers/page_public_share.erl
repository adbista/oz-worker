%%%-------------------------------------------------------------------
%%% @author Lukasz Opiola
%%% @copyright (C) 2018 ACK CYFRONET AGH
%%% This software is released under the MIT license 
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% This module implements dynamic_page_behaviour and is called
%%% when a public share URL (/share/:share_id) is visited.
%%%
%%% Returns HTTP 200 with:
%%%   - "Link" header carrying FAIR Signposting relations
%%%     (see share_signposting_api for the full specification)
%%%   - HTML body that immediately redirects the browser to the GUI
%%%     share page via window.location.replace() (no history entry)
%%%
%%% Rationale for HTTP 200 instead of HTTP 303:
%%%   FAIR assessment tools (e.g. F-UJI) require HTTP 200 on the
%%%   canonical landing page URL.  A 303 redirect would move the
%%%   Signposting Link headers to the redirect target, breaking the
%%%   signposting chain required by the FAIR Signposting spec and
%%%   RFC 9264 (Linkset).  window.location.replace() gives identical
%%%   UX to a 303 redirect while keeping the 200 status and Link
%%%   headers anchored to the canonical share URL.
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

handle(<<"HEAD">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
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
%% Resolves the Signposting Link header map and the GUI redirect URL
%% for a given share.
%%
%% On share-lookup failure the Link header map is empty and the URL
%% points to the bare GUI share path (best-effort, share may not exist).
%% @end
%%--------------------------------------------------------------------
-spec build_response_info(od_share:id(), cowboy_req:req()) ->
    {LinkHeaders :: #{binary() => binary()}, GuiUrl :: binary(),
     LinksetUrl :: binary(), JsonLd :: binary() | undefined}.
build_response_info(ShareId, Req) ->
    LinkHeaders = share_signposting_api:build_landing_link_header(ShareId, Req),
    LinksetUrl  = share_signposting_api:build_linkset_url(ShareId, Req),
    case share_logic:get_public_data(?ROOT, ShareId) of
        {ok, ShareData} ->
            MetadataFormat = get_metadata_format(ShareData),
            GuiUrl         = build_gui_url(ShareId, MetadataFormat),
            JsonLd         = share_signposting_api:build_jsonld(ShareId, ShareData, Req),
            {LinkHeaders, GuiUrl, LinksetUrl, JsonLd};
        {error, _} ->
            {#{}, build_gui_url(ShareId, undefined), LinksetUrl, undefined}
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds the absolute GUI URL for the share page, appending the
%% metadata format query parameter when the share has a typed handle.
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
%% Resolves the URL-friendly metadata format for a share by inspecting
%% the associated handle's OAI-PMH metadata schema.
%% Returns undefined when the share has no handle or the schema is unknown.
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
