%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Resolves metadata information for public handles pointing to shares.
%%% @end
%%%-------------------------------------------------------------------
-module(share_handle_metadata).
-author("Adam Bista").

-export([get_share_id/1, get_metadata_format/1]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Returns the share id for a public handle data map, but only when the
%% handle points to a share.
%% @end
%%--------------------------------------------------------------------
-spec get_share_id(HandleData :: map()) -> od_share:id() | undefined.
get_share_id(HandleData) ->
    case {
        maps:get(<<"resourceType">>, HandleData, undefined),
        maps:get(<<"resourceId">>, HandleData, undefined)
    } of
        {<<"Share">>, ShareId} when is_binary(ShareId) ->
            ShareId;
        _ ->
            undefined
    end.

%%--------------------------------------------------------------------
%% @doc
%% Returns the metadata format path segment for the handle's schema.
%% @end
%%--------------------------------------------------------------------
-spec get_metadata_format(HandleData :: map()) -> binary() | undefined.
get_metadata_format(HandleData) ->
    case maps:get(<<"metadataSchema">>, HandleData, undefined) of
        undefined ->
            undefined;
        Schema ->
            handle_metadata_schema:format_to_path(Schema)
    end.
