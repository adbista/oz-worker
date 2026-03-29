%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Codec for serialising/deserialising #imo_record{} to/from a
%%% binary string suitable for the datastore custom field type.
%%%
%%% The record is stored using erlang:term_to_binary (safe, compact)
%%% and base64-encoded so it fits in a string field.
%%%
%%% A failed decode (e.g. after a record shape change) simply returns
%%% `undefined`, which triggers recomputation from raw metadata on
%%% the next read.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_record_codec).
-author("Adam Bista").

-include("metadata/imo.hrl").

-export([encode/1, decode/1]).


%%--------------------------------------------------------------------
%% @doc
%% Encodes an #imo_record{} (or undefined) to a binary string
%% for datastore persistence.
%% @end
%%--------------------------------------------------------------------
-spec encode(undefined | #imo_record{}) -> binary().
encode(undefined) ->
    <<>>;
encode(#imo_record{} = Imo) ->
    base64:encode(erlang:term_to_binary(Imo, [compressed])).


%%--------------------------------------------------------------------
%% @doc
%% Decodes a binary string back to an #imo_record{} (or undefined).
%% Returns `undefined` on any decode failure — this is safe because
%% a cache miss will trigger recomputation from raw metadata.
%% @end
%%--------------------------------------------------------------------
-spec decode(binary()) -> undefined | #imo_record{}.
decode(<<>>) ->
    undefined;
decode(Bin) when is_binary(Bin) ->
    try
        erlang:binary_to_term(base64:decode(Bin))
    catch
        _:_ -> undefined
    end;
decode(_) ->
    undefined.
