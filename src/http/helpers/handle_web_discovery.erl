%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Builds the Schema.org JSON-LD document for a public share.
%%%
%%% The JSON-LD is embedded in the landing page HTML inside a
%%% <script type="application/ld+json"> block, making the share
%%% discoverable by web crawlers (Google Dataset Search, etc.).
%%% @end
%%%-------------------------------------------------------------------
-module(handle_web_discovery).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/logging.hrl").

-export([build_jsonld/3]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the Schema.org JSON-LD document for a share.
%%
%% Produces a Dataset / AboutPage JSON-LD document anchored at the
%% canonical landing page URL. When a PID is available it is used
%% as @id and also exposed as the "identifier" property.
%%
%% Returns JSON binary for embedding inside
%% <script type="application/ld+json"> in the landing page HTML.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld(od_share:id(), map(), cowboy_req:req()) -> binary().
build_jsonld(ShareId, ShareData, Req) ->
    LandingUrl  = handle_signposting:build_landing_url(ShareId, Req),
    Name        = maps:get(<<"name">>,        ShareData, <<"">>),
    Description = maps:get(<<"description">>, ShareData, <<"">>),

    CiteAs = case handle_signposting:build_cite_as_data(ShareData) of
        [{<<"cite-as">>, Pid}] -> Pid;
        []                     -> undefined
    end,

    Id = case CiteAs of
        undefined -> LandingUrl;
        _         -> CiteAs
    end,

    Base = #{
        <<"@context">> => <<"https://schema.org">>,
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
        %% TODO: license is hardcoded here, in the future it should be
        %% resolved dynamically from the share/handle metadata.
        <<"license">> => <<"https://creativecommons.org/publicdomain/zero/1.0/">>
    },
    M4 = case resolve_publisher_name(ShareData) of
        undefined     -> M3;
        PublisherName -> M3#{<<"publisher">> => #{
            <<"@type">> => <<"Organization">>,
            <<"name">>  => PublisherName
        }}
    end,
    json_utils:encode(M4, [pretty]).

%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
-spec resolve_publisher_name(map()) -> binary() | undefined.
resolve_publisher_name(_ShareData) ->
    oz_worker:get_name().
