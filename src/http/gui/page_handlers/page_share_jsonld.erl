-module(page_share_jsonld).
-author("Adam Bista").

-behaviour(dynamic_page_behaviour).

-include("http/gui_paths.hrl").
-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/http/codes.hrl").
-include_lib("ctool/include/http/headers.hrl").
-include_lib("ctool/include/logging.hrl").

-export([handle/2, build_manifest_jsonld/3]).

-define(CONTENT_TYPE_JSONLD, <<"application/ld+json">>).

-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        case share_logic:get_public_data(?ROOT, ShareId) of
            {ok, ShareData} ->
                JsonLd = build_manifest_jsonld(ShareId, ShareData, Req),
                cowboy_req:reply(?HTTP_200_OK, #{
                    ?HDR_CONTENT_TYPE => ?CONTENT_TYPE_JSONLD,
                    <<"cache-control">> => <<"public, max-age=3600">>
                }, JsonLd, Req);
            {error, _} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, #{
                    ?HDR_CONTENT_TYPE => <<"application/json">>
                }, <<"{\"error\":\"not_found\"}">>, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving share JSON-LD", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, #{
            ?HDR_CONTENT_TYPE => <<"text/plain">>
        }, <<"Internal server error">>, Req)
    end;

handle(<<"HEAD">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        case share_logic:get_public_data(?ROOT, ShareId) of
            {ok, _ShareData} ->
                cowboy_req:reply(?HTTP_200_OK, #{
                    ?HDR_CONTENT_TYPE => ?CONTENT_TYPE_JSONLD,
                    <<"cache-control">> => <<"public, max-age=3600">>
                }, Req);
            {error, _} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving share JSON-LD HEAD", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, Req)
    end.

%%--------------------------------------------------------------------
%% @doc
%% Builds the JSON-LD manifest for a share using Schema.org fields.
%% @end
%%--------------------------------------------------------------------
-spec build_manifest_jsonld(od_share:id(), map(), cowboy_req:req()) -> binary().
build_manifest_jsonld(ShareId, ShareData, Req) ->
    share_signposting_api:build_jsonld(ShareId, ShareData, Req).