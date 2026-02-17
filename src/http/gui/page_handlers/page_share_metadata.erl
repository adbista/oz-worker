%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2025 ACK CYFRONET AGH
%%% This software is released under the MIT license 
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% This module implements dynamic_page_behaviour and is called
%%% when share metadata XML endpoint is visited.
%%% Returns the metadata XML stored in the share's handle.
%%% Supports EDM, Dublin Core, and DataCite formats.
%%% @end
%%%-------------------------------------------------------------------
-module(page_share_metadata).
-author("Adam Bista").

-behaviour(dynamic_page_behaviour).

-include("http/gui_paths.hrl").
-include("datastore/oz_datastore_models.hrl").
-include("http/public_data/oai.hrl").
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
%% Handles GET and HEAD requests for share metadata XML.
%% Returns DataCite or Dublin Core XML metadata for the share.
%% @end
%%--------------------------------------------------------------------
-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    MetadataFormat = cowboy_req:binding(metadata_format, Req, <<"datacite">>),
    try
        case get_share_metadata_xml(ShareId, MetadataFormat) of
            {ok, XmlContent} ->
                cowboy_req:reply(?HTTP_200_OK, #{
                    ?HDR_CONTENT_TYPE => <<"application/xml; charset=utf-8">>,
                    <<"cache-control">> => <<"public, max-age=3600">>
                }, XmlContent, Req);
            {error, not_found} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"Metadata not found for this share">>, Req);
            {error, _Reason} ->
                cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"Failed to generate metadata">>, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving share metadata", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, #{
            ?HDR_CONTENT_TYPE => <<"text/plain">>
        }, <<"Internal server error">>, Req)
    end;

handle(<<"HEAD">>, Req) ->
    handle(<<"GET">>, Req).


%%%===================================================================
%%% Internal functions
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Retrieves metadata XML from share's handle.
%% Returns error if share has no handle.
%% @end
%%--------------------------------------------------------------------
-spec get_share_metadata_xml(od_share:id(), binary()) -> 
    {ok, binary()} | {error, term()}.
get_share_metadata_xml(ShareId, _MetadataFormat) ->
    case share_logic:get_public_data(?ROOT, ShareId) of
        {ok, ShareData} ->
            case maps:get(<<"handleId">>, ShareData, undefined) of
                undefined ->
                    {error, not_found};
                HandleId ->
                    get_handle_metadata(HandleId)
            end;
        {error, _} = Error ->
            Error
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Retrieves XML metadata from handle.
%% @end
%%--------------------------------------------------------------------
-spec get_handle_metadata(od_handle:id()) -> 
    {ok, binary()} | {error, term()}.
get_handle_metadata(HandleId) ->
    case handle_logic:get_public_data(?ROOT, HandleId) of
        {ok, HandleData} ->
            case maps:get(<<"metadata">>, HandleData, undefined) of
                undefined -> 
                    {error, not_found};
                RawMetadata ->
                    {ok, RawMetadata}
            end;
        {error, _} = Error ->
            Error
    end.
