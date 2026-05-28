%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Handler for the /handle/:handle_id/manifest-jsonld endpoint.
%%%
%%% Serves the Schema.org JSON-LD document for a share handle as a standalone
%%% HTTP resource with Content-Type: application/ld+json.
%%%
%%% The same content is also embedded in the landing page HTML, but
%%% exposing it here as a typed-link target allows FUJI (and other FAIR
%%% assessment tools) to satisfy the FsF-I1-01M "RDF-based typed link"
%%% sub-test via MetadataSources.RDF_SIGNPOSTING_LINKS.
%%% @end
%%%-------------------------------------------------------------------
-module(page_share_manifest_jsonld).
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
    HandleId = cowboy_req:binding(?HANDLE_ID_BINDING, Req),
    try
        case handle_logic:get_public_data(?ROOT, HandleId) of
            {ok, HandleData} ->
                case share_handle_metadata:get_share_id(HandleData) of
                    undefined ->
                        cowboy_req:reply(?HTTP_404_NOT_FOUND, Req);
                    ShareId ->
                        case handle_metadata_cache:get_or_generate(HandleId) of
                            undefined ->
                                cowboy_req:reply(?HTTP_404_NOT_FOUND, Req);
                            JsonLd ->
                                Headers = maps:merge(
                                    #{?HDR_CONTENT_TYPE => <<"application/ld+json">>},
                                    handle_signposting:build_linkset_link_header(ShareId)
                                ),
                                cowboy_req:reply(?HTTP_200_OK, Headers, JsonLd, Req)
                        end
                end;
            {error, _} ->
                cowboy_req:reply(?HTTP_404_NOT_FOUND, Req)
        end
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while serving handle JSON-LD", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_500_INTERNAL_SERVER_ERROR, Req)
    end.
