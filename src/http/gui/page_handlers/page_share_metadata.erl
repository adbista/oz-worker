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
handle(<<"HEAD">>, Req) -> handle(<<"GET">>, Req);
handle(<<"GET">>, Req) ->
    ShareId        = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    MetadataFormat = cowboy_req:binding(metadata_format, Req),
    try
        case get_share_metadata(ShareId, MetadataFormat) of
            {ok, XmlContent, ContentType, MetadataProfile} ->
                Headers0 = maps:merge(
                    #{?HDR_CONTENT_TYPE => ContentType},
                    handle_signposting:build_linkset_link_header(ShareId, Req)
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
    end.

%%%===================================================================
%%% Internal functions
%%%===================================================================

%% Fetches raw metadata XML for a share, identified by the URL format name
%% (e.g. "dc", "datacite", "edm", "openaire"). Returns {ok, XmlBinary, ContentType}
%% or an error when the share/handle does not exist or the format does not match.
-spec get_share_metadata(od_share:id(), binary()) ->
    {ok, XmlContent :: binary(), ContentType :: binary(), MetadataProfile :: binary() | undefined}
    | {error, not_found | format_mismatch}.
get_share_metadata(ShareId, RequestedFormat) ->
    case share_logic:get_public_data(?ROOT, ShareId) of
        {error, _} ->
            {error, not_found};
        {ok, ShareData} ->
            case maps:get(<<"handleId">>, ShareData, undefined) of
                undefined ->
                    %% share has no handle → no structured metadata available
                    {error, not_found};
                HandleId ->
                    case handle_logic:get_public_data(?ROOT, HandleId) of
                        {error, _} ->
                            {error, not_found};
                        {ok, HandleData} ->
                            case maps:get(<<"metadataSchema">>, HandleData, undefined) of
                                undefined ->
                                    {error, not_found};
                                MetadataSchema ->
                                    case handle_metadata_schema:format_matches_schema(RequestedFormat, MetadataSchema) of
                                        false ->
                                            {error, format_mismatch};
                                        true ->
                                            RawMetadata = maps:get(<<"metadata">>, HandleData),
                                            ContentType = handle_metadata_schema:schema_to_content_type(MetadataSchema),
                                            {MetadataProfile, _OaiProfile} = handle_metadata_schema:schema_to_profiles(MetadataSchema),
                                            {ok, RawMetadata, ContentType, MetadataProfile}
                                    end
                            end
                    end
            end
    end.
