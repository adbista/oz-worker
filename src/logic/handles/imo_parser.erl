%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Dispatcher: routes IMO parsing to the correct schema-specific parser
%%% based on the metadata_schema identifier.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-export([parse/2, enrich_with_defaults/2]).


%%--------------------------------------------------------------------
%% @doc
%% Parses a parsed XML element into an #imo_record{} using the
%% parser matching the given metadata schema.
%% @end
%%--------------------------------------------------------------------
-spec parse(od_handle:metadata_schema(), #xmlElement{}) ->
    {ok, #imo_record{}} | {error, invalid_metadata | unsupported_schema}.
parse(Schema, XmlElement) when Schema =:= <<"oai_dc">>; Schema =:= <<"dc">> ->
    imo_dc_parser:parse(XmlElement);
parse(Schema, XmlElement) when Schema =:= <<"oai_datacite">>; Schema =:= <<"datacite">> ->
    imo_datacite_parser:parse(XmlElement);
parse(Schema, XmlElement) when Schema =:= <<"oai_openaire">>; Schema =:= <<"openaire">> ->
    imo_openaire_parser:parse(XmlElement);
parse(<<"edm">>, XmlElement) ->
    imo_edm_parser:parse(XmlElement);
parse(_, _) ->
    {error, unsupported_schema}.


%%%===================================================================
%%% IMO enrichment — adds fallback defaults for FAIR compliance
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc Enriches the IMO with fallback values:
%% - "Anonymous" creator when none is present
%% - Handle creation_time as issued date when no date is available
%% - "Dataset" keyword always present
%% @end
%%--------------------------------------------------------------------
-spec enrich_with_defaults(#imo_record{}, non_neg_integer()) -> #imo_record{}.
enrich_with_defaults(Imo, CreationTime) ->
    Imo1 = maybe_add_fallback_creator(Imo),
    Imo2 = maybe_add_fallback_date(Imo1, CreationTime),
    ensure_dataset_keyword(Imo2).


%% @private
-spec maybe_add_fallback_creator(#imo_record{}) -> #imo_record{}.
maybe_add_fallback_creator(#imo_record{creators = [_ | _]} = Imo) ->
    Imo;
maybe_add_fallback_creator(Imo) ->
    Imo#imo_record{creators = [#imo_agent{name = <<"Anonymous">>}]}.


%% @private
-spec maybe_add_fallback_date(#imo_record{}, non_neg_integer()) -> #imo_record{}.
maybe_add_fallback_date(#imo_record{dates = [_ | _]} = Imo, _) ->
    Imo;
maybe_add_fallback_date(#imo_record{publication_year = PY} = Imo, _) when PY =/= undefined ->
    Imo;
maybe_add_fallback_date(Imo, CreationTime) when is_integer(CreationTime), CreationTime > 0 ->
    {{Y, M, D}, _} = calendar:gregorian_seconds_to_datetime(
        CreationTime + 62167219200  %% POSIX epoch -> Gregorian seconds
    ),
    DateBin = iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Y, M, D])),
    Imo#imo_record{dates = [#imo_date{value = DateBin, date_type = <<"Issued">>}]};
maybe_add_fallback_date(Imo, _) ->
    Imo.


%% @private
-spec ensure_dataset_keyword(#imo_record{}) -> #imo_record{}.
ensure_dataset_keyword(#imo_record{subjects = Subjects} = Imo) ->
    HasDataset = lists:any(fun(#imo_subject{value = V}) ->
        string:lowercase(binary_to_list(V)) =:= "dataset"
    end, Subjects),
    case HasDataset of
        true -> Imo;
        false -> Imo#imo_record{subjects = [#imo_subject{value = <<"Dataset">>} | Subjects]}
    end.
