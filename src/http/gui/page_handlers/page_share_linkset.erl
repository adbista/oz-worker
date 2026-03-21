%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Minimal handler for the RFC 9264 linkset endpoint at /share/:id/linkset.
%%% All linkset logic lives in handle_signposting.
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

-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"HEAD">>, Req) -> handle(<<"GET">>, Req);
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        case share_logic:get_public_data(?ROOT, ShareId) of
            {ok, ShareData} ->
                Json = handle_signposting:build_linkset_json(ShareId, ShareData, Req),
                cowboy_req:reply(?HTTP_200_OK, #{
                    ?HDR_CONTENT_TYPE => <<"application/linkset+json">>
                }, Json, Req);
            {error, _} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving share linkset", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, Req)
    end.
