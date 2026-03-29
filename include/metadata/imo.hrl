%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Intermediate Metadata Object (IMO) record definition.
%%%
%%% This record represents the SUM of all metadata terms found across
%%% the four supported metadata schemas:
%%%   - Dublin Core (oai_dc)
%%%   - DataCite (oai_datacite)
%%%   - OpenAIRE (oai_openaire)
%%%   - EDM / Eureka3D (edm)
%%%
%%% Each field corresponds to a concrete XML element or attribute from
%%% at least one source schema. Fields not present in a given schema
%%% remain at their default (undefined for scalars, [] for lists).
%%%
%%% The parsers (one per schema) populate the fields they know about.
%%% The converters downstream consume this record.
%%% @end
%%%-------------------------------------------------------------------

-ifndef(IMO_HRL).
-define(IMO_HRL, 1).

%%%===================================================================
%%% Sub-records
%%%===================================================================

-record(imo_identifier, {
    value :: binary(),
    type = undefined :: undefined | binary(),
    is_primary = false :: boolean()
}).

-record(imo_title, {
    value :: binary(),
    lang = undefined :: undefined | binary()
}).

-record(imo_agent, {
    name :: binary(),
    name_type = undefined :: undefined | binary(),
    family_name = undefined :: undefined | binary(),
    given_name = undefined :: undefined | binary(),
    affiliation = undefined :: undefined | binary()
}).

-record(imo_date, {
    value :: binary(),
    date_type = undefined :: undefined | binary()
}).

-record(imo_description, {
    value :: binary(),
    description_type = undefined :: undefined | binary()
}).

-record(imo_rights, {
    text = undefined :: undefined | binary(),
    uri = undefined :: undefined | binary()
}).

-record(imo_resource_type, {
    value = undefined :: undefined | binary(),
    general = undefined :: undefined | binary(),
    uri = undefined :: undefined | binary()
}).

-record(imo_content_url, {
    url :: binary(),
    relation = undefined :: undefined | is_shown_by | is_shown_at | web_resource
}).

%%%===================================================================
%%% Main record
%%%===================================================================

-record(imo_record, {
    source_schema :: dc | datacite | openaire | edm,

    %% dc:       <dc:identifier>
    %% datacite: <identifier identifierType="...">, <alternateIdentifier alternateIdentifierType="...">
    %% openaire: <datacite:identifier identifierType="...">, <datacite:alternateIdentifier ...>
    %% edm:      <dc:identifier> inside ProvidedCHO
    identifiers = [] :: [#imo_identifier{}],

    %% dc:       <dc:title>
    %% datacite: <titles> → <title>
    %% openaire: <datacite:titles> → <datacite:title>
    %% edm:      <dc:title xml:lang="..."> inside <edm:ProvidedCHO>
    titles = [] :: [#imo_title{}],

    %% edm:      <dcterms:alternative> inside <edm:ProvidedCHO>
    %% Kept separate from titles because Schema.org maps these to
    %% `alternateName` (recommended by Google Dataset Search), not `name`.
    %% TODO: DataCite/OpenAIRE parsers could populate this from
    %%       <title titleType="AlternativeTitle">.
    alternative_titles = [] :: [#imo_title{}],

    %% dc:       <dc:creator>
    %% datacite: <creators> → <creator> → <creatorName nameType="...">, <familyName>, <givenName>, <affiliation>
    %% openaire: <datacite:creators> → <datacite:creator> → <datacite:creatorName>, <datacite:familyName>, ...
    creators = [] :: [#imo_agent{}],

    %% dc:       <dc:contributor>
    contributors = [] :: [#imo_agent{}],

    %% dc:       <dc:publisher>
    %% datacite: <publisher>
    %% edm:      <edm:dataProvider>, <edm:provider> inside <ore:Aggregation>
    %% Note: EDM dataProvider/provider are semantically aggregation-chain roles,
    %% not the CHO's publisher. They are mapped here as a pragmatic fallback
    %% because EDM records rarely contain dc:publisher on ProvidedCHO, and
    %% Google Dataset Search requires publisher for proper citation.
    publishers = [] :: [binary()],

    %% datacite: <publicationYear>
    publication_year = undefined :: undefined | binary(),

    %% dc:       <dc:date>
    %% datacite: <dates> → <date dateType="...">
    %% openaire: <datacite:dates> → <datacite:date dateType="...">
    dates = [] :: [#imo_date{}],

    %% dc:       <dc:subject>
    subjects = [] :: [binary()],

    %% dc:       <dc:description>
    %% datacite: <descriptions> → <description descriptionType="...">
    %% edm:      <dc:description> inside <edm:ProvidedCHO>, <dc:description> inside <edm:WebResource>
    %% Note: EDM descriptions from ProvidedCHO and WebResource are both stored
    %% here but distinguished by description_type. WebResource descriptions
    %% (description_type = <<"WebResource">>) describe the digital representation
    %% and are routed by the converter to distribution.description, while
    %% ProvidedCHO descriptions feed the dataset-level Schema.org description.
    descriptions = [] :: [#imo_description{}],

    %% dc:       <dc:type>
    %% datacite: <resourceType resourceTypeGeneral="...">
    %% openaire: <oaire:resourceType resourceTypeGeneral="..." uri="...">
    %% edm:      <dc:type> inside <edm:ProvidedCHO>, <edm:type> inside <edm:ProvidedCHO>
    %% Note: In EDM, dc:type (CHO type, e.g. "book") and edm:type (media
    %% category, e.g. "TEXT") carry different semantics. They are mapped
    %% to value and general respectively — the converter emits both as
    %% `additionalType`, filtering out values that duplicate @type.
    resource_type = undefined :: undefined | #imo_resource_type{},

    %% dc:       <dc:format>
    %% edm:      <dc:type> inside <edm:WebResource> (e.g. "PMG", "3D", "JPG")
    %% Note: In EDM, dc:type inside WebResource serves as a media format label,
    %% semantically closer to dc:format than to dc:type on ProvidedCHO.
    %% Mapping to formats avoids a separate field while correctly feeding
    %% the converter's encodingFormat on distribution items.
    formats = [] :: [binary()],

    %% dc:       <dc:language>
    %% openaire: <dc:language>
    %% edm:      <dc:language> inside <edm:ProvidedCHO>
    languages = [] :: [binary()],

    %% dc:       <dc:rights>
    %% openaire: <datacite:rights rightsURI="...">
    %% edm:      <edm:rights rdf:resource="..."/> inside <edm:WebResource> and <ore:Aggregation>
    %% Note: EDM rights from WebResource and Aggregation are merged here.
    %% Formally, WebResource rights take precedence over Aggregation rights
    %% in Europeana, but for Schema.org JSON-LD output they are all emitted
    %% as dcterms:rights entries. License is hardcoded separately.
    rights = [] :: [#imo_rights{}],

    %% dc:       <dc:source>
    sources = [] :: [binary()],

    %% dc:       <dc:relation>
    relations = [] :: [binary()],

    %% dc:       <dc:coverage>
    %% Note: dc:coverage mixes spatial and temporal data in a way that
    %% cannot be reliably split. It is kept as-is and emitted via
    %% dcterms:coverage. EDM provides dcterms:spatial and dcterms:temporal
    %% as separate elements — those go to the dedicated fields below,
    %% which map to Google-recommended spatialCoverage/temporalCoverage.
    coverage = [] :: [binary()],

    %% edm:      <dcterms:spatial> inside <edm:ProvidedCHO>
    spatial = [] :: [binary()],

    %% edm:      <dcterms:temporal> inside <edm:ProvidedCHO>
    temporal = [] :: [binary()],

    %% edm:      <dcterms:isPartOf> inside <edm:ProvidedCHO>
    is_part_of = [] :: [binary()],

    %% edm:      rdf:resource attr on <edm:isShownBy>, rdf:resource attr on <edm:isShownAt>
    %% Note: rdf:about on edm:WebResource is NOT added here — it is an RDF
    %% node identifier that typically duplicates the edm:isShownBy URL.
    %% The `relation` atom distinguishes URL roles. isShownAt URLs are
    %% contextual pages (not downloads) — the converter emits them as
    %% subjectOf WebPage, while isShownBy URLs go to distribution.
    content_urls = [] :: [#imo_content_url{}],

    %% datacite: inferred from xmlns attr on <resource> (e.g. "4" from "http://datacite.org/schema/kernel-4")
    schema_version = undefined :: undefined | binary()
}).

-type imo_record() :: #imo_record{}.

-endif.
