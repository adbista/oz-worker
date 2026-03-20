%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Dynamic page handler for the Schema.org JSON-LD manifest endpoint
%%% at /share/:share_id/manifest.jsonld.
%%% Also exposes build_manifest_jsonld/3 for use by page_public_share.
%%% @end
%%%-------------------------------------------------------------------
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
    end.

%%--------------------------------------------------------------------
%% @doc
%% Builds the Schema.org JSON-LD manifest for a share.
%%
%% Produces a Dataset / AboutPage JSON-LD document anchored at the
%% canonical landing page URL.  When a PID/DOI is available it is used
%% as @id and also exposed as the "identifier" property.
%%
%% Returns a pretty-printed JSON binary suitable for embedding inside
%% <script type="application/ld+json"> in the landing page HTML.
%% @end
%%--------------------------------------------------------------------
-spec build_manifest_jsonld(od_share:id(), map(), cowboy_req:req()) -> binary().
build_manifest_jsonld(ShareId, ShareData, Req) ->
    LandingUrl  = handle_signposting:build_landing_url(ShareId, Req),
    Name        = maps:get(<<"name">>,        ShareData, <<"">>),
    Description = maps:get(<<"description">>, ShareData, <<"">>),

    CiteAs = case handle_signposting:build_cite_as_data(ShareData) of
        [{<<"cite-as">>, Pid}] -> Pid;
        []                     -> undefined
    end,

    %% Prefer DOI as canonical @id; fall back to landing URL
    Id = case CiteAs of
        undefined -> LandingUrl;
        _         -> CiteAs
    end,

    Base = #{
        %% Inline @context avoids RDFLib making a network request to schema.org
        %% during JSON-LD parsing (which causes SSL timeout in isolated environments).
        <<"@context">> => #{<<"@vocab">> => <<"https://schema.org/">>},
        <<"@type">>    => [<<"Dataset">>, <<"AboutPage">>],
        <<"@id">>      => Id,
        <<"url">>      => LandingUrl,
        <<"name">>     => Name
    },

    M1 = case Description of
        <<"">> -> Base;
        D      -> Base#{<<"description">> => D}
    end,
    M2 = case CiteAs of
        undefined -> M1;
        Pid2      -> M1#{<<"identifier">> => Pid2}
    end,
    M3 = M2#{
        <<"isAccessibleForFree">> => true,
        <<"conditionsOfAccess">> => <<"Open access">>,
        <<"license">> => <<"https://creativecommons.org/publicdomain/zero/1.0/">>
    },
    M4 = case resolve_publisher_name(ShareData) of
        undefined     -> M3;
        PublisherName -> M3#{<<"publisher">> => #{
            <<"@type">> => <<"Organization">>,
            <<"name">>  => PublisherName
        }}
    end,
    M5 = case handle_signposting:build_content_url(ShareId, Req) of
        undefined  -> M4;
        ContentUrl -> M4#{<<"distribution">> => #{
            <<"@type">>          => <<"DataDownload">>,
            <<"contentUrl">>     => ContentUrl,
            <<"encodingFormat">> => <<"application/x-tar">>
        }}
    end,
    json_utils:encode(M5, [pretty]).


%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
-spec resolve_publisher_name(map()) -> binary() | undefined.
resolve_publisher_name(_ShareData) ->
    oz_worker:get_name().