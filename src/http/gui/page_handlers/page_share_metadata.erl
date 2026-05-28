%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2025 ACK CYFRONET AGH
%%% This software is released under the MIT license 
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Dynamic page handler for /handle/:handle_id/metadata/:format.
%%% Returns the raw metadata XML stored in the handle.
%%% Supported formats: dc, datacite, openaire, edm.
%%% @end
%%%-------------------------------------------------------------------
-feature(maybe_expr, enable).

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
%% @end
%%--------------------------------------------------------------------
-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"HEAD">>, Req) -> handle(<<"GET">>, Req);
handle(<<"GET">>, Req) ->
    HandleId       = cowboy_req:binding(?HANDLE_ID_BINDING, Req),
    MetadataFormat = cowboy_req:binding(metadata_format, Req),
    try
        case get_handle_metadata(HandleId, MetadataFormat) of
            {ok, ShareId, XmlContent, ContentType, MetadataProfile} ->
                Headers0 = maps:merge(
                    #{?HDR_CONTENT_TYPE => ContentType},
                    handle_signposting:build_linkset_link_header(ShareId)
                ),
                Headers = case MetadataProfile of
                    undefined ->
                        Headers0;
                    _ ->
                        #{<<"link">> := LinkVal} = Headers0,
                        Headers0#{<<"link">> => <<LinkVal/binary, ", <", MetadataProfile/binary, ">; rel=\"profile\"">>}
                end,
                cowboy_req:reply(?HTTP_200_OK, Headers, XmlContent, Req);
            {error, not_found} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"Metadata not found for this handle">>, Req);
            {error, format_mismatch} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"This handle does not have metadata in the requested format">>, Req);
            {error, _Reason} ->
                cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"Failed to generate metadata">>, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving handle metadata for ~s/~s",
            [HandleId, MetadataFormat], Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, #{
            ?HDR_CONTENT_TYPE => <<"text/plain">>
        }, <<"Internal server error">>, Req)
    end.

%%%===================================================================
%%% Internal functions
%%%===================================================================

%% Fetches raw metadata XML for a handle, identified by the URL format name
%% (e.g. "dc", "datacite", "edm", "openaire"). Returns {ok, XmlBinary, ContentType}
%% or an error when the handle does not exist or the format does not match.
-spec get_handle_metadata(od_handle:id(), binary()) ->
    {ok, ShareId :: od_share:id(), XmlContent :: binary(), ContentType :: binary(),
        MetadataProfile :: binary() | undefined}
    | {error, not_found | format_mismatch}.
get_handle_metadata(HandleId, RequestedFormat) ->
    maybe
        {ok, HandleData} ?= handle_logic:get_public_data(?ROOT, HandleId),
        {ok, ShareId} ?= require_defined_value(share_handle_metadata:get_share_id(HandleData)),
        {ok, MetadataSchema} ?= require_defined_map_value(<<"metadataSchema">>, HandleData),
        true ?= handle_metadata_schema:format_matches_schema(RequestedFormat, MetadataSchema),
        {ok, RawMetadata} ?= require_defined_map_value(<<"metadata">>, HandleData),
        ContentType = handle_metadata_schema:schema_to_content_type(MetadataSchema),
        {MetadataProfile, _OaiProfile} = handle_metadata_schema:schema_to_profiles(MetadataSchema),
        {ok, ShareId, RawMetadata, ContentType, MetadataProfile}
    else
        {error, _} ->
            {error, not_found};
        false ->
            {error, format_mismatch}
    end.


%% @private
-spec require_defined_map_value(term(), map()) -> {ok, term()} | {error, not_found}.
require_defined_map_value(Key, Map) ->
    case maps:get(Key, Map, undefined) of
        undefined -> {error, not_found};
        Value -> {ok, Value}
    end.


%% @private
-spec require_defined_value(term()) -> {ok, term()} | {error, not_found}.
require_defined_value(undefined) -> {error, not_found};
require_defined_value(Value) -> {ok, Value}.
