%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2025 ACK CYFRONET AGH
%%% This software is released under the MIT license 
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Dynamic page handler for /share/:share_id/metadata/:format.
%%% Returns the raw metadata XML stored in the share's handle.
%%% Supported formats: dc, datacite, openaire, edm.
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
%% @end
%%--------------------------------------------------------------------
-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"GET">>, Req) ->
    ShareId        = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    MetadataFormat = cowboy_req:binding(metadata_format, Req),
    try
        case get_share_metadata_xml(ShareId, MetadataFormat) of
            {ok, XmlContent, ContentType} ->
                cowboy_req:reply(?HTTP_200_OK, #{
                    ?HDR_CONTENT_TYPE => ContentType,
                    <<"cache-control">> => <<"public, max-age=3600">>
                }, XmlContent, Req);
            {error, not_found} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"Metadata not found for this share">>, Req);
            {error, format_mismatch} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"text/plain">>
                }, <<"This share does not have metadata in the requested format">>, Req);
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
%% Retrieves metadata XML for the share's handle in the requested format.
%% @end
%%--------------------------------------------------------------------
-spec get_share_metadata_xml(od_share:id(), binary()) ->
    {ok, binary(), binary()} | {error, term()}.
get_share_metadata_xml(ShareId, RequestedFormat) ->
    case share_logic:get_public_data(?ROOT, ShareId) of
        {ok, ShareData} ->
            case maps:get(<<"handleId">>, ShareData, undefined) of
                undefined ->
                    {error, not_found};
                HandleId ->
                    get_handle_metadata(HandleId, RequestedFormat)
            end;
        {error, _} = Error ->
            Error
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Retrieves XML metadata from a handle, checking the format matches.
%% @end
%%--------------------------------------------------------------------
-spec get_handle_metadata(od_handle:id(), binary()) ->
    {ok, binary(), binary()} | {error, term()}.
get_handle_metadata(HandleId, RequestedFormat) ->
    case handle_logic:get_public_data(?ROOT, HandleId) of
        {ok, HandleData} ->
            MetadataSchema = maps:get(<<"metadataSchema">>, HandleData, <<"datacite">>),
            case share_signposting_api:metadata_format_matches_schema(RequestedFormat, MetadataSchema) of
                false ->
                    ?debug("Metadata format mismatch: requested ~p but handle has ~p",
                           [RequestedFormat, MetadataSchema]),
                    {error, format_mismatch};
                true ->
                    case maps:get(<<"metadata">>, HandleData, undefined) of
                        undefined ->
                            {error, not_found};
                        RawMetadata ->
                            ContentType = share_signposting_api:schema_to_content_type(MetadataSchema),
                            {ok, RawMetadata, ContentType}
                    end
            end;
        {error, _} = Error ->
            Error
    end.
