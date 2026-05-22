%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Dynamic page handler for /share/:share_id/ro-crate-metadata.json.
%%% Serves detached RO-Crate 1.2 JSON-LD cached in od_handle.
%%% Endpoint is exposed only for shares with supported metadata schemas:
%%% dc, datacite, openaire, edm.
%%% @end
%%%-------------------------------------------------------------------
-module(page_share_ro_crate).
-author("Adam Bista").

-behaviour(dynamic_page_behaviour).

-include("http/gui_paths.hrl").
-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/http/codes.hrl").
-include_lib("ctool/include/http/headers.hrl").
-include_lib("ctool/include/logging.hrl").

-export([handle/2]).

-define(RO_CRATE_PROFILE, <<"https://w3id.org/ro/crate">>).
-define(RO_CRATE_CONTENT_TYPE, <<"application/ld+json; profile=\"https://w3id.org/ro/crate\"">>).

%%%===================================================================
%%% API
%%%===================================================================

-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"HEAD">>, Req) -> handle(<<"GET">>, Req);
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        case get_share_ro_crate(ShareId) of
            {ok, RoCrateJson} ->
                Headers0 = maps:merge(
                    #{?HDR_CONTENT_TYPE => ?RO_CRATE_CONTENT_TYPE},
                    handle_signposting:build_linkset_link_header(ShareId)
                ),
                #{<<"link">> := LinkVal} = Headers0,
                Headers = Headers0#{<<"link">> =>
                    <<LinkVal/binary, ", <", ?RO_CRATE_PROFILE/binary, ">; rel=\"profile\"">>},
                cowboy_req:reply(?HTTP_200_OK, Headers, RoCrateJson, Req);
            {error, unsupported_schema} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"RO-Crate not supported for this share metadata schema">>, Req);
            {error, not_found} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"RO-Crate metadata not found for this share">>, Req);
            {error, _Reason} ->
                cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"Failed to generate RO-Crate metadata">>, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving share RO-Crate for ~s", [ShareId], Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, #{
            ?HDR_CONTENT_TYPE => <<"text/plain">>
        }, <<"Internal server error">>, Req)
    end.

%%%===================================================================
%%% Internal functions
%%%===================================================================

-spec get_share_ro_crate(od_share:id()) -> {ok, binary()} | {error, not_found | unsupported_schema | term()}.
get_share_ro_crate(ShareId) ->
    case share_logic:get_public_data(?ROOT, ShareId) of
        {error, _} ->
            {error, not_found};
        {ok, ShareData} ->
            case handle_metadata_schema:get_metadata_format(ShareData) of
                undefined ->
                    {error, unsupported_schema};
                _ ->
                    build_share_ro_crate(ShareId, ShareData)
            end
    end.


-spec build_share_ro_crate(od_share:id(), map()) -> {ok, binary()} | {error, not_found}.
build_share_ro_crate(_ShareId, ShareData) ->
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            {error, not_found};
        HandleId ->
            case handle_metadata_cache:get_detached_ro_crate_or_generate(HandleId) of
                undefined ->
                    {error, not_found};
                RoCrateJson ->
                    {ok, RoCrateJson}
            end
    end.
