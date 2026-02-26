%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% This module implements dynamic_page_behaviour and handles requests for
%%% the RFC 9264 linkset document at /share/:share_id/linkset.
%%%
%%% Returns HTTP 200 with:
%%%   - Content-Type: application/linkset+json
%%%   - Link: <landing_url>; rel="anchor"  (optional back-reference per RFC 9264)
%%%   - Body: linkset JSON containing all FAIR Signposting relations
%%%           (cite-as, type, describedby) for the share
%%%
%%% The linkset document is the single authoritative source of all
%%% signposting relations.  The landing page (/share/:id) discovers
%%% it via its Link header and also embeds it inline in the HTML body.
%%% @end
%%%-------------------------------------------------------------------
-module(page_share_linkset).
-author("Adam Bista").

-behaviour(dynamic_page_behaviour).

-include("http/gui_paths.hrl").
-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/http/codes.hrl").
-include_lib("ctool/include/http/headers.hrl").
-include_lib("ctool/include/logging.hrl").

-export([handle/2]).

-define(CONTENT_TYPE_LINKSET, <<"application/linkset+json">>).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% {@link dynamic_page_behaviour} callback handle/2.
%%
%% GET  – serves the application/linkset+json document.
%% HEAD – same headers, no body.
%% @end
%%--------------------------------------------------------------------
-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        case share_logic:get_public_data(?ROOT, ShareId) of
            {ok, ShareData} ->
                LinksetJson = share_signposting_api:build_linkset_json(ShareId, ShareData, Req),
                LandingUrl  = share_signposting_api:build_landing_url(ShareId, Req),
                %% Optional back-reference to the landing page per RFC 9264 §6
                AnchorLink  = <<"<", LandingUrl/binary, ">; rel=\"anchor\"">>,
                cowboy_req:reply(?HTTP_200_OK, #{
                    ?HDR_CONTENT_TYPE => ?CONTENT_TYPE_LINKSET,
                    <<"link">>        => AnchorLink
                }, LinksetJson, Req);
            {error, _} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"application/json">>
                }, <<"{\"error\":\"not_found\"}">>, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error serving share linkset", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_400_BAD_REQUEST, Req)
    end;

handle(<<"HEAD">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        case share_logic:get_public_data(?ROOT, ShareId) of
            {ok, _ShareData} ->
                LandingUrl = share_signposting_api:build_landing_url(ShareId, Req),
                AnchorLink = <<"<", LandingUrl/binary, ">; rel=\"anchor\"">>,
                cowboy_req:reply(?HTTP_200_OK, #{
                    ?HDR_CONTENT_TYPE => ?CONTENT_TYPE_LINKSET,
                    <<"link">>        => AnchorLink
                }, Req);
            {error, _} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error serving share linkset HEAD", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_400_BAD_REQUEST, Req)
    end.
